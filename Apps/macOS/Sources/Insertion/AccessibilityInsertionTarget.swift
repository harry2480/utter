import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import UtterCore
import UtterText
import os

/// Accessibility API による入力対象の取得と読み書き（INS-01, INS-02, INS-05）と、Realtime Direct の範囲の置き換え（AC-15）。
/// Edit Mode の選択範囲の読み取り・選び直し（AC-14）も行う。
///
/// AXInsertionProbe（#41）と同じ方法を使う。入力欄の値はメモリ上の比較にだけ使い、記録・表示しない。
/// Accessibility が未許可なら、フォーカス中の要素は取れず（`nil`）、書き込みは送信前の失敗になる。
@MainActor
final class AccessibilityInsertionTarget: InsertionTargetInspector, RealtimeDirectFieldAccess,
  SelectionFieldAccess, SelectionBoundsReading
{
  /// 応答しないアプリで固まらないように、問い合わせの待ち時間を短くする（秒）
  static let messagingTimeout: Float = 1.0

  private enum Attribute {
    static let focusedUIElement = "AXFocusedUIElement"
    static let focusedApplication = "AXFocusedApplication"
    static let role = "AXRole"
    static let windows = "AXWindows"
    static let subrole = "AXSubrole"
    static let value = "AXValue"
    static let selectedText = "AXSelectedText"
    static let selectedTextRange = "AXSelectedTextRange"
    static let secureTextFieldSubrole = "AXSecureTextField"
    static let boundsForRange = "AXBoundsForRange"
    static let parent = "AXParent"
    static let focusedWindow = "AXFocusedWindow"
    static let children = "AXChildren"
    static let webAreaRole = "AXWebArea"
    static let selectedTextMarkerRange = "AXSelectedTextMarkerRange"
    static let stringForTextMarkerRange = "AXStringForTextMarkerRange"
  }

  private struct Element {
    let element: AXUIElement
    let pid: pid_t
    /// 入力欄が取れない Electron 製のアプリで、アプリの要素そのものを入力対象にしたか（`FocusedElementLookup`）
    var isApplicationLevel = false

    /// AX で書き込んでよい要素。アプリの要素そのものには書き込まない（相手のアプリの応答に頼らず、送信前に失敗させる）
    var writableElement: AXUIElement? { isApplicationLevel ? nil : element }
  }

  private static let logger = Logger(subsystem: "utter.mac", category: "insertion")
  /// 最後にログへ残した、代わりの経路に進んだときのエラーコード
  private var loggedFallbackCodes: [Int32]?
  /// 許可がないことをログへ残したか（同じ状態の間は1回だけ残す）
  private var loggedUntrusted = false
  /// 最後にログへ残した、どの経路でも取れなかったときのエラーコード（同じ失敗が続く間は1回だけ残す）
  private var loggedFailureCodes: [Int32]?
  private let electronApps = ElectronAppDetector()
  /// AX ツリーの公開を促して待ったアプリ（#471）。機能ごとのインスタンスで共有し、同じアプリでは待ち直さない。
  /// pid の再利用で別のアプリを取り違えないよう、起動日時と組にする
  private static var treeRequestedApps: Set<RequestedApp> = []

  private struct RequestedApp: Hashable {
    let pid: pid_t
    let launchDate: Date?
  }

  private var registry = TargetIdentityRegistry<Element>(
    isSame: { $0.pid == $1.pid && CFEqual($0.element, $1.element) },
    makeID: { InsertionTargetID(rawValue: UUID().uuidString) })

  // MARK: InsertionTargetInspector

  func recordTarget() -> InsertionTargetID? {
    guard let focused = focusedElement() else {
      registry.clear()
      return nil
    }
    return registry.record(focused)
  }

  func recordTarget(ifFocused id: InsertionTargetID) -> Bool {
    guard let focused = focusedElement() else { return false }
    return registry.record(focused, ifIdentifiedAs: id)
  }

  func focusedTarget() -> FocusedInsertionTarget? {
    guard let focused = focusedElement() else { return nil }
    return FocusedInsertionTarget(
      id: registry.identify(focused),
      app: NSRunningApplication(processIdentifier: focused.pid)?.bundleIdentifier,
      secureField: secureFieldSignal(focused),
      isApplicationLevel: focused.isApplicationLevel,
      isElectronApp: electronApps.isElectron(
        bundleURL: NSRunningApplication(processIdentifier: focused.pid)?.bundleURL))
  }

  func secureEventInput() -> SensitiveSignal {
    IsSecureEventInputEnabled() ? .on : .off
  }

  // MARK: InsertionFieldAccess

  func snapshot(of target: InsertionTargetID) -> FieldSnapshot {
    guard let element = registry.element(for: target)?.element else {
      return FieldSnapshot(value: nil, selection: nil)
    }
    return FieldSnapshot(value: string(element, Attribute.value), selection: selection(element))
  }

  func value(of target: InsertionTargetID) -> String? {
    registry.element(for: target).flatMap { string($0.element, Attribute.value) }
  }

  func insertAtSelection(_ text: String, into target: InsertionTargetID) -> InsertionResponse {
    guard let element = registry.element(for: target)?.writableElement,
      isSettable(element, Attribute.selectedText)
    else { return .rejectedBeforeSend }
    let error = AXUIElementSetAttributeValue(
      element, Attribute.selectedText as CFString, text as CFString)
    return error == .success ? .succeeded : .failedAfterSend
  }

  // MARK: RealtimeDirectFieldAccess

  func replace(
    _ range: UTF16TextRange, with replacement: String, caretLocation: Int,
    in target: InsertionTargetID
  ) -> InsertionResponse {
    guard let element = registry.element(for: target)?.writableElement,
      isSettable(element, Attribute.selectedTextRange),
      isSettable(element, Attribute.selectedText)
    else { return .rejectedBeforeSend }
    // 範囲を選択してから選択中のテキストを置き換える。値全体（AXValue）の書き換えと違い、アプリ標準の Undo に載りやすい
    // 成功を返しても範囲を変えないアプリでは、今のカーソル位置へ書き込んでしまうため、選択できたことを読み戻して確かめる
    guard setSelection(element, location: range.location, length: range.length),
      selection(element) == FieldSnapshot.Selection(location: range.location, length: range.length)
    else {
      return .rejectedBeforeSend
    }
    let error = AXUIElementSetAttributeValue(
      element, Attribute.selectedText as CFString, replacement as CFString)
    guard error == .success else { return .failedAfterSend }
    return setSelection(element, location: caretLocation, length: 0)
      ? .succeeded : .failedAfterSend
  }

  // MARK: SelectionFieldAccess（Edit Mode・翻訳, AC-14, #437）

  func selectedText(of target: InsertionTargetID) -> String? {
    registry.element(for: target).flatMap { string($0.element, Attribute.selectedText) }
  }

  func documentSelection(of target: InsertionTargetID) -> DocumentSelection {
    guard let element = registry.element(for: target) else { return .noDocument }
    // 応答の遅いアプリでメインスレッドを止め続けないよう、探して読むまでの全体の時間を限る
    let deadline = ContinuousClock.now + Self.documentSearchBudget
    // 待ち時間の設定は要素に残る。入力欄の要素は registry が持ち続けるため、探し終えたら元の待ち時間に戻す
    defer { AXUIElementSetMessagingTimeout(element.element, Self.messagingTimeout) }
    var foundArea = false
    var text: String?
    // 本文を見つけたらその場で選択を読む（残りの探索で時間を使い切っても、見つけた本文の選択を読めるように）
    forEachWebArea(around: element, until: deadline) { area in
      foundArea = true
      // 空白だけの選択は使えないため、探すのをやめずに次の本文を調べる
      guard let selected = selectedText(inWebArea: area, until: deadline),
        !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return false }
      text = selected
      return true
    }
    if let text { return .text(text) }
    return foundArea ? .empty : .noDocument
  }

  /// 入力欄を含む Web の本文（`AXWebArea`）を近いものから順に `visit` に渡す。`visit` が `true` を返したらやめる。
  /// アプリの要素そのものを入力対象にした Electron 製のアプリは親をたどれないため、フォーカス中のウインドウの中から探す
  private func forEachWebArea(
    around element: Element, until deadline: ContinuousClock.Instant,
    _ visit: (AXUIElement) -> Bool
  ) {
    var visited = 0
    if !element.isApplicationLevel {
      var current = element.element
      for _ in 0..<Self.ancestorLimit {
        guard limit(current, until: deadline) else { return }
        if string(current, Attribute.role) == Attribute.webAreaRole {
          visited += 1
          if visit(current) || visited >= Self.webAreaLimit { return }
        }
        guard limit(current, until: deadline),
          let parent = copy(current, Attribute.parent),
          CFGetTypeID(parent) == AXUIElementGetTypeID()
        else { break }
        current = unsafeDowncast(parent, to: AXUIElement.self)
      }
    }
    guard visited == 0 else { return }
    let app = AXUIElementCreateApplication(element.pid)
    guard limit(app, until: deadline), let window = copy(app, Attribute.focusedWindow),
      CFGetTypeID(window) == AXUIElementGetTypeID()
    else { return }
    forEachWebArea(below: unsafeDowncast(window, to: AXUIElement.self), until: deadline, visit)
  }

  /// ウインドウの下を浅いほうから探して、見つけた `AXWebArea` を `visit` に渡す。
  /// 応答の遅いアプリで止まり続けないよう、調べる要素の数を限る
  private func forEachWebArea(
    below root: AXUIElement, until deadline: ContinuousClock.Instant,
    _ visit: (AXUIElement) -> Bool
  ) {
    var queue = [root]
    var checked = 0
    var areas = 0
    while !queue.isEmpty, checked < Self.descendantLimit, areas < Self.webAreaLimit {
      let current = queue.removeFirst()
      checked += 1
      guard limit(current, until: deadline) else { return }
      if string(current, Attribute.role) == Attribute.webAreaRole {
        // 本文の中までは探さない（中の要素は多い）
        areas += 1
        if visit(current) { return }
        continue
      }
      guard limit(current, until: deadline) else { return }
      if let children = copy(current, Attribute.children) as? [AXUIElement] {
        queue.append(contentsOf: children)
      }
    }
  }

  /// `AXWebArea` で選択中のテキスト。`AXSelectedText` で読めなければ、選択の位置（`AXSelectedTextMarkerRange`）から読む。
  /// 締切を過ぎてから読めた文は使わない
  private func selectedText(inWebArea area: AXUIElement, until deadline: ContinuousClock.Instant)
    -> String?
  {
    guard limit(area, until: deadline) else { return nil }
    if let text = string(area, Attribute.selectedText), !text.isEmpty {
      return ContinuousClock.now < deadline ? text : nil
    }
    guard limit(area, until: deadline), let range = copy(area, Attribute.selectedTextMarkerRange),
      limit(area, until: deadline)
    else { return nil }
    var value: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        area, Attribute.stringForTextMarkerRange as CFString, range, &value) == .success,
      ContinuousClock.now < deadline
    else { return nil }
    return value as? String
  }

  /// 次の問い合わせの待ち時間を、締切までの残り時間以下にする。締切を過ぎていれば `false`
  private func limit(_ element: AXUIElement, until deadline: ContinuousClock.Instant) -> Bool {
    let remaining = deadline - ContinuousClock.now
    guard remaining > .zero else { return false }
    let seconds =
      Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
    AXUIElementSetMessagingTimeout(element, min(Self.messagingTimeout, Float(seconds)))
    return true
  }

  /// 入力欄から親をたどる段数の上限
  private static let ancestorLimit = 80
  /// ウインドウの下で調べる要素の数の上限
  private static let descendantLimit = 300
  /// 集める `AXWebArea` の数の上限
  private static let webAreaLimit = 4
  /// 本文を探して選択中の文を読むまでの全体の時間の上限（超えたら探すのをやめ、読めなかったとする）
  private static let documentSearchBudget: Duration = .milliseconds(500)

  func select(_ range: FieldSnapshot.Selection, in target: InsertionTargetID) -> Bool {
    guard let element = registry.element(for: target)?.writableElement,
      isSettable(element, Attribute.selectedTextRange)
    else { return false }
    var cfRange = CFRange(location: range.location, length: range.length)
    guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
    return AXUIElementSetAttributeValue(
      element, Attribute.selectedTextRange as CFString, value) == .success
  }

  func secureField(of target: InsertionTargetID) -> SensitiveSignal {
    guard let element = registry.element(for: target) else { return .unknown }
    return secureFieldSignal(element)
  }

  // MARK: SelectionBoundsReading（翻訳・気軽に聞くのパネルの位置, #438）

  func selectionBounds(of target: InsertionTargetID) -> CGRect? {
    // アプリの要素そのものを入力対象にした Electron 製のアプリは、選択範囲を読めない
    guard let element = registry.element(for: target), !element.isApplicationLevel,
      let range = copy(element.element, Attribute.selectedTextRange),
      CFGetTypeID(range) == AXValueGetTypeID()
    else { return nil }
    var value: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        element.element, Attribute.boundsForRange as CFString, range, &value) == .success,
      let value, CFGetTypeID(value) == AXValueGetTypeID()
    else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &rect) else {
      return nil
    }
    return SelectionBounds.accessibilityRect(rect)
  }

  // MARK: - AX

  /// フォーカス中の要素。システム全体から取れないアプリ（Electron など）は、フォーカス中のアプリ経由で取る
  private func focusedElement() -> Element? {
    guard AXIsProcessTrusted() else {
      if !loggedUntrusted {
        loggedUntrusted = true
        Self.logger.notice("アクセシビリティが許可されていないため、入力欄を取れません")
      }
      return nil
    }
    loggedUntrusted = false
    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, Self.messagingTimeout)
    let lookup = FocusedElementLookup<AXUIElement>(
      systemFocusedElement: { Self.query(systemWide, Attribute.focusedUIElement) },
      systemFocusedApplication: { Self.query(systemWide, Attribute.focusedApplication) },
      frontmostApplication: {
        NSWorkspace.shared.frontmostApplication.map {
          AXUIElementCreateApplication($0.processIdentifier)
        }
      },
      focusedElement: { app in
        AXUIElementSetMessagingTimeout(app, Self.messagingTimeout)
        return Self.query(app, Attribute.focusedUIElement)
      },
      isApplicationLevelAllowed: { [electronApps] app in
        var pid: pid_t = 0
        guard AXUIElementGetPid(app, &pid) == .success else { return false }
        return electronApps.isElectron(
          bundleURL: NSRunningApplication(processIdentifier: pid)?.bundleURL)
      },
      isSameApplication: { first, second in
        var firstPID: pid_t = 0
        var secondPID: pid_t = 0
        return AXUIElementGetPid(first, &firstPID) == .success
          && AXUIElementGetPid(second, &secondPID) == .success && firstPID == secondPID
      },
      requestTree: { [weak self] app in self?.requestTree(app) ?? false },
      pause: { Thread.sleep(forTimeInterval: Self.treeRetryPause) })
    var failureCodes: [Int32] = []
    guard let result = lookup.resolveRequestingTree(failureCodes: &failureCodes) else {
      // どの経路でも取れなかった。同じ失敗が続く間は1回だけ、エラーコードだけを残す（要素や値の中身・アプリ名は出さない）
      if loggedFailureCodes != failureCodes {
        loggedFailureCodes = failureCodes
        Self.logger.notice("フォーカス中の入力欄を取れませんでした: \(failureCodes, privacy: .public)")
      }
      return nil
    }
    loggedFailureCodes = nil
    if result.route == .frontmostApplication || result.route == .applicationLevel,
      loggedFallbackCodes != result.failureCodes
    {
      // 経路が変わったときだけ残す（エラーコードだけ。要素や値の中身・アプリ名は出さない）
      loggedFallbackCodes = result.failureCodes
      Self.logger.notice(
        "システム全体から入力欄を取れないため、代わりの経路（\(String(describing: result.route), privacy: .public)）で取りました: \(result.failureCodes, privacy: .public)"
      )
    }
    let element = result.element
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success else { return nil }
    AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
    return Element(
      element: element, pid: pid, isApplicationLevel: result.route == .applicationLevel)
  }

  /// AX ツリーの公開を促した後の探し直しの間隔（`FocusedElementLookup.treeRetryLimit` 回まで）
  private static let treeRetryPause: TimeInterval = 0.1

  /// アプリとそのウインドウに役割（`AXRole`）を問い合わせて、AX ツリーの公開を促す（#471）。読むだけで、属性は書き換えない。
  ///
  /// Chromium は、VoiceOver が動いていないときに役割の問い合わせを受けると、基本のアクセシビリティ（ネイティブ API と
  /// Web コンテンツ）を有効にする。公開されるとそのアプリのメモリは増えうるが、公開を求める属性を設定するのと違い、
  /// ウインドウの動きなどは変えない。問い合わせは毎回送る（公開をやめたアプリにも促し直す）が、待つのは同じアプリで
  /// 最初の1回だけにし、そのときだけ `true`（待つ価値がある）を返す
  private func requestTree(_ app: AXUIElement) -> Bool {
    var pid: pid_t = 0
    guard AXUIElementGetPid(app, &pid) == .success else { return false }
    AXUIElementSetMessagingTimeout(app, Self.treeRequestTimeout)
    _ = Self.role(of: app)
    var windows: CFTypeRef?
    if AXUIElementCopyAttributeValue(app, Attribute.windows as CFString, &windows) == .success,
      let windows = windows as? [AXUIElement]
    {
      // ウインドウの多いアプリで止まり続けないよう、先頭の数件だけにする
      for window in windows.prefix(Self.treeRequestWindowLimit) {
        AXUIElementSetMessagingTimeout(window, Self.treeRequestTimeout)
        _ = Self.role(of: window)
      }
    }
    // 終了したアプリは持ち続けない
    Self.treeRequestedApps = Self.treeRequestedApps.filter {
      NSRunningApplication(processIdentifier: $0.pid) != nil
    }
    let launchDate = NSRunningApplication(processIdentifier: pid)?.launchDate
    return Self.treeRequestedApps.insert(RequestedApp(pid: pid, launchDate: launchDate)).inserted
  }

  /// 公開を促すときに役割を問い合わせるウインドウの数の上限
  private static let treeRequestWindowLimit = 3

  /// 公開を促す問い合わせ1回の待ち時間の上限（応答しないアプリで止まり続けない）
  private static let treeRequestTimeout: Float = 0.25

  private static func role(of element: AXUIElement) -> AXError {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, Attribute.role as CFString, &value)
  }

  private static func query(
    _ element: AXUIElement, _ attribute: String
  ) -> FocusedElementLookup<AXUIElement>.Query {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    guard error == .success else { return .failed(code: error.rawValue) }
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
      return .failed(code: AXError.noValue.rawValue)
    }
    return .found(unsafeDowncast(value, to: AXUIElement.self))
  }

  /// セキュア入力欄か。subrole がない要素は該当しない。問い合わせ自体が失敗したら判定できない（7章）。
  ///
  /// subrole のない入力欄（多くの NSTextView・Web の textarea など）を判定できない扱いにすると、ほぼすべての入力欄で挿入できなくなる。
  /// パスワード欄は AppKit・WebKit では `AXSecureTextField` を公開し（ほかのアプリは要実機確認）、多くはフォーカス中にシステムのセキュア入力も有効にするため、
  /// 両方の信号を併用して判定する（7章）
  private func secureFieldSignal(_ target: Element) -> SensitiveSignal {
    // アプリの要素を入力対象にした Electron 製のアプリは、入力欄の属性を読めない。Chromium はパスワード欄にフォーカスがある間
    // システムのセキュア入力を有効にするため、それで判定する（7章, docs/アーキテクチャ.md）
    if target.isApplicationLevel {
      return IsSecureEventInputEnabled() ? .on : .off
    }
    let element = target.element
    var value: CFTypeRef?
    switch AXUIElementCopyAttributeValue(element, Attribute.subrole as CFString, &value) {
    case .success:
      return (value as? String) == Attribute.secureTextFieldSubrole ? .on : .off
    case .noValue, .attributeUnsupported:
      return .off
    default:
      return .unknown
    }
  }

  private func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return error == .success ? value : nil
  }

  private func string(_ element: AXUIElement, _ attribute: String) -> String? {
    copy(element, attribute) as? String
  }

  private func selection(_ element: AXUIElement) -> FieldSnapshot.Selection? {
    guard let value = copy(element, Attribute.selectedTextRange),
      CFGetTypeID(value) == AXValueGetTypeID()
    else { return nil }
    var range = CFRange()
    guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range) else {
      return nil
    }
    return FieldSnapshot.Selection(location: range.location, length: range.length)
  }

  private func setSelection(_ element: AXUIElement, location: Int, length: Int) -> Bool {
    var range = CFRange(location: location, length: length)
    guard let value = AXValueCreate(.cfRange, &range) else { return false }
    return AXUIElementSetAttributeValue(element, Attribute.selectedTextRange as CFString, value)
      == .success
  }

  private func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
    var settable = DarwinBoolean(false)
    let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
    return error == .success && settable.boolValue
  }
}
