import UtterCore

// 入力欄の選択範囲を読み、確かめてから置き換え、元に戻す共通部品（#437）。Edit Mode（AC-14）と翻訳（TRN-02・04・05）が使う。
// 選択テキスト・置き換えた文字列は、どれも記録・ログ出力しない。

/// 入力欄の選択範囲の読み取りと置き換え（Accessibility）。
///
/// 値と選択範囲の読み取り・`kAXSelectedTextAttribute` への書き込みは `InsertionFieldAccess` のものを使う。
@MainActor
protocol SelectionFieldAccess: InsertionFieldAccess {
  /// 選択中のテキスト（`kAXSelectedTextAttribute`）。読めなければ `nil`
  func selectedText(of target: InsertionTargetID) -> String?
  /// 選択範囲を変える（`kAXSelectedTextRangeAttribute`, UTF-16 単位）。変えられたら `true`
  func select(_ range: FieldSnapshot.Selection, in target: InsertionTargetID) -> Bool
  /// 入力欄がセキュア属性（パスワード欄）か。要素が見つからなければ判定できない（`.unknown`）
  func secureField(of target: InsertionTargetID) -> SensitiveSignal
  /// 入力欄を含む文書（Web の本文）で選択中のテキスト。
  ///
  /// Electron 製のチャットアプリなどでは、本文の文を選んでもフォーカスは入力欄に残り、入力欄の選択は空のままになる。
  /// そのときに、入力欄の外で選んだ文を読むために使う
  func documentSelection(of target: InsertionTargetID) -> DocumentSelection
}

extension SelectionFieldAccess {
  func documentSelection(of target: InsertionTargetID) -> DocumentSelection { .noDocument }
}

/// 入力欄を含む文書で選択中のテキストを読んだ結果
enum DocumentSelection: Equatable, Sendable {
  /// 入力欄が文書（Web の本文）の中にない
  case noDocument
  /// 文書はあるが、選択中のテキストを読めない・選んでいない
  case empty
  case text(String)
}

/// 選択範囲を読めなかった理由。
enum SelectionCaptureFailure: Error, Hashable, Sendable {
  /// Accessibility が未許可で、選択範囲を読めない（PERM-02）
  case accessibilityNotTrusted
  /// フォーカス中の入力欄が見つからない
  case targetMissing
  /// パスワード欄・セキュア入力・機密アプリ・除外アプリ、または判定できない（7章）
  case sensitiveInput(Set<SensitiveInputReason>)
  /// 選択されたテキストがない
  case noSelection
  /// 値・選択範囲を読めない、または食い違っていて、置き換えと復元を確かめられない
  case selectionUnreadable
}

/// 自動で置き換え・復元せず、文字列を退避した理由。
enum SelectionReplacementFailure: Error, Hashable, Sendable {
  /// Accessibility が未許可になった（PERM-02）
  case accessibilityNotTrusted
  /// 入力欄が見つからない・値を読めない
  case targetMissing
  /// パスワード欄・セキュア入力・機密アプリ・除外アプリ、または判定できない（7章）
  case sensitiveInput(Set<SensitiveInputReason>)
  /// 確認中に選択範囲の文字列が変わった。利用者の入力を上書きしないよう置き換えない
  case selectionChanged
  /// 選択範囲が動いていて、元の範囲を選び直せなかった。別の位置へ書き込まないよう置き換えない
  case cannotReselect
  /// 書き込みを拒否された、または読み戻しで変化がないと確かめた
  case replacementFailed
  /// 置き換えた後に該当範囲が書き換えられていた。利用者の入力を上書きしないよう元に戻さない
  case changedSinceCommit
}

/// 読んだ選択範囲。選択テキストを持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
struct CapturedSelection: Hashable, Sendable {
  let target: InsertionTargetID
  /// 読んだときの前面アプリ（機密の判定に使う）
  let app: String?
  /// 選択範囲（UTF-16 単位）
  let range: FieldSnapshot.Selection
  let text: String
}

/// 置き換えた選択範囲。元に戻す前の確認に使う。本文を持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
struct ReplacedSelection: Hashable, Sendable {
  let target: InsertionTargetID
  let app: String?
  /// 置き換えたテキストが入っている範囲（UTF-16 単位）
  let range: FieldSnapshot.Selection
  /// 元の選択テキストが入っていた範囲の長さ（UTF-16 単位）
  let originalLength: Int
  let originalText: String
  let replacementText: String
  /// 置き換える前と後の値の長さ（UTF-16 単位）。⌘Z などで戻ったかの判定に使う。値そのものは持たない
  let valueLengthBefore: Int
  let valueLengthAfter: Int

  init(_ selection: CapturedSelection, replacedWith text: String, valueLengthBefore: Int) {
    target = selection.target
    app = selection.app
    range = FieldSnapshot.Selection(location: selection.range.location, length: text.utf16.count)
    originalLength = selection.range.length
    originalText = selection.text
    replacementText = text
    self.valueLengthBefore = valueLengthBefore
    valueLengthAfter = valueLengthBefore - selection.range.length + text.utf16.count
  }

  /// 置き換えた範囲を、さらに別の文字列で置き換えた（翻訳で別の訳案へ替えた, #441）。元に戻す先は最初の原文のまま
  init(_ previous: ReplacedSelection, replacedWith text: String) {
    target = previous.target
    app = previous.app
    range = FieldSnapshot.Selection(location: previous.range.location, length: text.utf16.count)
    originalLength = previous.originalLength
    originalText = previous.originalText
    replacementText = text
    valueLengthBefore = previous.valueLengthBefore
    valueLengthAfter = previous.valueLengthBefore - previous.originalLength + text.utf16.count
  }

  /// 置き換えたテキストが入っている範囲を、読んだ選択範囲として扱う（置き換え直しの確認に使う）
  var currentSelection: CapturedSelection {
    CapturedSelection(target: target, app: app, range: range, text: replacementText)
  }
}

extension CapturedSelection: CustomStringConvertible, CustomReflectable {
  /// 本文は出さず、範囲と文字数だけを出す（7章）
  var description: String {
    "CapturedSelection(range: \(range.location)+\(range.length), characters: \(text.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: ["range": "\(range.location)+\(range.length)", "characters": text.count],
      displayStyle: .struct)
  }
}

extension ReplacedSelection: CustomStringConvertible, CustomReflectable {
  /// 本文は出さず、範囲と文字数だけを出す（7章）
  var description: String {
    "ReplacedSelection(range: \(range.location)+\(range.length), "
      + "originalCharacters: \(originalText.count), replacementCharacters: \(replacementText.count))"
  }

  var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "range": "\(range.location)+\(range.length)",
        "originalCharacters": originalText.count,
        "replacementCharacters": replacementText.count,
      ],
      displayStyle: .struct)
  }
}

/// 置き換えの結果と、置き換える前の値の長さ（UTF-16 単位）
struct SelectionReplacement: Hashable, Sendable {
  let result: InsertionResult
  let valueLengthBefore: Int
}

/// 元に戻す前に、置き換えた範囲がどうなっているか
enum SelectionRestorationCheck: Hashable, Sendable {
  /// 置き換えたテキストのまま。元に戻してよい（値を読めないときも、書き戻しの前の確認に任せる）
  case stillReplaced
  /// アプリの取り消し（⌘Z）などで、すでに元のテキストに戻っていた
  case alreadyRestored
  /// 置き換えた後に該当範囲が書き換えられていた。上書きしない
  case changed
}

/// 読む入力欄（記録した識別子と、読んだときの前面アプリ）
private struct ReadingFocus {
  let id: InsertionTargetID
  let app: String?
}

/// 選択を読んだ結果。`canReplace` が `false` なら、値と選択範囲を確かめられず、置き換え・復元には使えない（コピーだけ使える）
struct SelectionReading {
  let selection: CapturedSelection
  let canReplace: Bool
}

/// 選択範囲を読み、確かめてから置き換え、元に戻す（#437）。
///
/// - 選択テキストは、フォーカス中の入力欄の `kAXSelectedTextAttribute` と、値・選択範囲から切り出した文字列が一致する場合だけ使う。
///   置き換えの読み戻しと元に戻す前の確認に値と範囲が要るため、読めない入力欄では読まない
/// - パスワード欄・セキュア入力・機密アプリ・除外アプリでは、選択範囲を読まず、書き込まない（7章）
/// - 置き換えるときは、読んだときと同じ要素の同じ範囲に元の文字列が残っていることを確かめてから
///   `kAXSelectedTextAttribute` に書き込み、読み戻す。成功不明でも書き込み直さない（INS-05）
@MainActor
final class SelectionReplacer {
  private let inspector: any InsertionTargetInspector
  private let field: any SelectionFieldAccess
  private let permissions: any InsertionPermissions
  private let clock: any InsertionClock
  private let sensitivePolicy: @MainActor () -> SensitiveInputPolicy
  private let timing: InsertionTiming

  /// - Parameter sensitivePolicy: 機密入力の判定。利用者の除外アプリを反映するため、判定のたびに呼ぶ（7章, AC-12）
  init(
    inspector: any InsertionTargetInspector,
    field: any SelectionFieldAccess,
    permissions: any InsertionPermissions,
    clock: any InsertionClock,
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    timing: InsertionTiming = InsertionTiming()
  ) {
    self.inspector = inspector
    self.field = field
    self.permissions = permissions
    self.clock = clock
    self.sensitivePolicy = sensitivePolicy
    self.timing = timing
  }

  // MARK: - 読む

  /// フォーカス中の入力欄の選択範囲を読む。読む前に機密入力かを判定し、該当すれば読まない（7章）
  func capture() -> Result<CapturedSelection, SelectionCaptureFailure> {
    let result = focusedForReading().flatMap(readRange).flatMap(recorded)
    if case .failure(let failure) = result {
      AppLog.insertion.notice("選択範囲を読めませんでした: 理由=\(AppLog.label(failure), privacy: .public)")
    }
    return result
  }

  /// `capture()` で読み、値や選択範囲を確かめられない入力欄（Web ページ・読み取り専用の文書など）なら、選択中のテキストだけを読む
  /// （気軽に聞くで質問に添える ASK-03、翻訳のコピーだけの始め方 TRN-02）。
  /// 入力欄は最初の1回で記録して決め、読み直しでフォーカスが移っても別の入力欄は読まない。
  /// 選択中のテキストだけを読んだ結果は置き換え・復元に使えない（`canReplace` が `false`）。範囲は読めればそれを、
  /// 読めなければ文の長さを入れる（送る直前の機密の判定には入力欄と前面アプリを使う）。空白だけなら選択がないとみなす
  /// `includingDocument` が `true` なら、入力欄で選んでいないときに、入力欄を含む文書（Web の本文）で選んだ文も読む（翻訳 TRN-02）。
  /// 気軽に聞くは開くときに選択を黙って添えるため読まない（前に本文で選んだ文が残っていても、知らないうちに添えない）
  func captureAllowingTextOnly(includingDocument: Bool = false) -> Result<
    SelectionReading, SelectionCaptureFailure
  > {
    // 読めた入力欄だけを記録する（読めなければ前に記録した入力欄を手放さない）
    let result = readAllowingTextOnly(includingDocument: includingDocument).flatMap { reading in
      recorded(reading.selection).map { _ in reading }
    }
    switch result {
    case .success(let reading):
      AppLog.insertion.notice(
        "選択範囲を読みました: 置き換えられる=\(reading.canReplace, privacy: .public) 文字数=\(reading.selection.text.count, privacy: .public)"
      )
    case .failure(let failure):
      AppLog.insertion.notice("選択範囲を読めませんでした: 理由=\(AppLog.label(failure), privacy: .public)")
    }
    return result
  }

  private func readAllowingTextOnly(includingDocument: Bool) -> Result<
    SelectionReading, SelectionCaptureFailure
  > {
    switch focusedForReading() {
    case .failure(let failure):
      return .failure(failure)
    case .success(let focus):
      let fieldFailure: SelectionCaptureFailure
      switch readRange(of: focus) {
      case .success(let captured):
        return .success(SelectionReading(selection: captured, canReplace: true))
      case .failure(.selectionUnreadable):
        switch readTextOnly(of: focus) {
        case .success(let captured):
          return .success(SelectionReading(selection: captured, canReplace: false))
        case .failure(let failure):
          fieldFailure = failure
        }
      case .failure(.noSelection):
        fieldFailure = .noSelection
      case .failure(let failure):
        return .failure(failure)
      }
      // 入力欄で選んでいない・読めないときは、入力欄を含む文書（Web の本文）で選んだ文を読む。
      // Electron 製のチャットアプリでは、本文を選んでもフォーカスが入力欄に残る。置き換えには使えない
      guard includingDocument else { return .failure(fieldFailure) }
      let document = field.documentSelection(of: focus.id)
      if case .text(let text) = document, !text.allSatisfy(\.isWhitespace) {
        let range = FieldSnapshot.Selection(location: 0, length: text.utf16.count)
        return .success(
          SelectionReading(
            selection: CapturedSelection(
              target: focus.id, app: focus.app, range: range, text: text),
            canReplace: false))
      }
      return .failure(fieldFailure)
    }
  }

  /// 権限を確かめ、フォーカス中の入力欄を調べて、機密入力でないことを確かめる。
  /// ここでは記録し直さない（読めなかったときに、前に記録した入力欄の識別子を手放さない。記録は読めた後の `recorded`）
  private func focusedForReading() -> Result<ReadingFocus, SelectionCaptureFailure> {
    guard permissions.isAccessibilityTrusted() else { return .failure(.accessibilityNotTrusted) }
    guard let focused = inspector.focusedTarget() else { return .failure(.targetMissing) }
    let reasons = decision(secureField: focused.secureField, app: focused.app).reasons
    guard reasons.isEmpty else { return .failure(.sensitiveInput(reasons)) }
    return .success(ReadingFocus(id: focused.id, app: focused.app))
  }

  /// 選択を読めた入力欄を記録する。読む間にフォーカスが別の入力欄へ移っていれば、記録を変えずに読めなかったとする
  private func recorded(_ captured: CapturedSelection) -> Result<
    CapturedSelection, SelectionCaptureFailure
  > {
    guard inspector.recordTarget(ifFocused: captured.target) else {
      return .failure(.targetMissing)
    }
    return .success(captured)
  }

  private func readRange(of focus: ReadingFocus) -> Result<
    CapturedSelection, SelectionCaptureFailure
  > {
    let snapshot = field.snapshot(of: focus.id)
    guard let range = snapshot.selection else { return .failure(.selectionUnreadable) }
    guard range.length > 0 else { return .failure(.noSelection) }
    guard let value = snapshot.value, let selected = field.selectedText(of: focus.id),
      Self.text(in: value, at: range) == selected
    else { return .failure(.selectionUnreadable) }
    return .success(
      CapturedSelection(target: focus.id, app: focus.app, range: range, text: selected))
  }

  private func readTextOnly(of focus: ReadingFocus) -> Result<
    CapturedSelection, SelectionCaptureFailure
  > {
    guard let text = field.selectedText(of: focus.id) else { return .failure(.selectionUnreadable) }
    guard !text.allSatisfy(\.isWhitespace) else { return .failure(.noSelection) }
    let range =
      field.snapshot(of: focus.id).selection
      ?? FieldSnapshot.Selection(location: 0, length: text.utf16.count)
    return .success(CapturedSelection(target: focus.id, app: focus.app, range: range, text: text))
  }

  // MARK: - 判定

  /// 読んだ入力欄と、読んだときの前面アプリで、いまの入力先を判定する（送る直前の確認, AC-12）
  func sensitivity(of target: InsertionTargetID, app: String?) -> SensitiveInputDecision {
    decision(secureField: field.secureField(of: target), app: app)
  }

  /// いまの前面（フォーカス中の要素と前面アプリ）を判定する（気軽に聞くの ASK-04, #446）。
  /// フォーカス中の要素が分からなければ判定できないとして抑止する
  func currentFocus() -> (target: FocusedInsertionTarget?, decision: SensitiveInputDecision) {
    guard let focused = inspector.focusedTarget() else { return (nil, Self.undeterminedDecision) }
    return (focused, decision(secureField: focused.secureField, app: focused.app))
  }

  /// 入力先を判定できないときの結果。送らない・書き込まない
  static var undeterminedDecision: SensitiveInputDecision {
    SensitiveInputPolicy().decide(
      SensitiveInputContext(secureField: .unknown, secureEventInput: .unknown, app: nil))
  }

  private func decision(secureField: SensitiveSignal, app: String?) -> SensitiveInputDecision {
    let context = SensitiveInputContext(
      secureField: secureField, secureEventInput: inspector.secureEventInput(), app: app)
    return sensitivePolicy().decide(context)
  }

  // MARK: - 置き換え

  /// `range` に `expected` があることを確かめてから、その範囲を `text` に置き換えて読み戻す。
  func replace(
    in target: InsertionTargetID, app: String?, range: FieldSnapshot.Selection,
    expected: String, with text: String
  ) async -> Result<SelectionReplacement, SelectionReplacementFailure> {
    let result = await performReplace(
      in: target, app: app, range: range, expected: expected, with: text)
    switch result {
    case .success(let replacement):
      AppLog.insertion.notice(
        "選択範囲を置き換えました: 結果=\(AppLog.label(replacement.result), privacy: .public)")
    case .failure(let failure):
      AppLog.insertion.notice("選択範囲を置き換えられませんでした: 理由=\(AppLog.label(failure), privacy: .public)")
    }
    return result
  }

  private func performReplace(
    in target: InsertionTargetID, app: String?, range: FieldSnapshot.Selection,
    expected: String, with text: String
  ) async -> Result<SelectionReplacement, SelectionReplacementFailure> {
    guard permissions.isAccessibilityTrusted() else { return .failure(.accessibilityNotTrusted) }
    let reasons = sensitivity(of: target, app: app).reasons
    guard reasons.isEmpty else { return .failure(.sensitiveInput(reasons)) }

    var before = field.snapshot(of: target)
    guard let value = before.value else { return .failure(.targetMissing) }
    // 確認中・確定後に利用者が書き換えていたら、その入力を上書きしない
    guard Self.text(in: value, at: range) == expected else { return .failure(.selectionChanged) }
    if before.selection != range {
      // 選択範囲が動いていれば元の範囲を選び直す。選び直せなければ、別の位置へ書き込まないよう置き換えない
      guard field.select(range, in: target) else { return .failure(.cannotReselect) }
      before = field.snapshot(of: target)
      guard before.selection == range, let value = before.value,
        Self.text(in: value, at: range) == expected
      else { return .failure(.selectionChanged) }
    }

    let response = field.insertAtSelection(text, into: target)
    let readBack =
      response == .rejectedBeforeSend
      ? .unavailable : await readBack(target: target, before: before, text: text)
    let result = InsertionResult.classify(
      route: .accessibility, response: response, readBack: readBack)
    return result.mayHaveInserted
      ? .success(
        SelectionReplacement(
          result: result, valueLengthBefore: (before.value ?? value).utf16.count))
      : .failure(.replacementFailed)
  }

  /// アプリが値を反映するまで待ちながら読み戻す（`InsertionExecutor` と同じ待ち方, INS-05）
  private func readBack(target: InsertionTargetID, before: FieldSnapshot, text: String) async
    -> InsertionReadBack
  {
    let deadline = clock.elapsed() + timing.readBackTimeout
    var last = ReadBackEvaluator.evaluate(
      before: before, after: field.value(of: target), text: text)
    while last != .matches, last != .unavailable, clock.elapsed() < deadline {
      if Task.isCancelled { return .unavailable }
      await clock.sleep(for: timing.readBackInterval)
      last = ReadBackEvaluator.evaluate(
        before: before, after: field.value(of: target), text: text)
    }
    return last != .matches && Task.isCancelled ? .unavailable : last
  }

  // MARK: - 元に戻す

  /// 書き戻しの前に、該当範囲が置き換えたテキストのままか確かめる。
  ///
  /// 範囲の文字列だけでは、置き換えたテキストが元のテキストを含む場合（会議 → 会議室）や削除の場合に取り違えるため、値の長さも比べる
  func restorationCheck(of replaced: ReplacedSelection) -> SelectionRestorationCheck {
    guard let value = field.value(of: replaced.target) else { return .stillReplaced }
    let length = value.utf16.count
    let originalRange = FieldSnapshot.Selection(
      location: replaced.range.location, length: replaced.originalLength)
    if length == replaced.valueLengthBefore,
      Self.text(in: value, at: originalRange) == replaced.originalText
    {
      return .alreadyRestored
    }
    let stillReplaced =
      Self.text(in: value, at: replaced.range) == replaced.replacementText
      && (!replaced.replacementText.isEmpty || length == replaced.valueLengthAfter)
    return stillReplaced ? .stillReplaced : .changed
  }

  /// 置き換えた範囲を元のテキストへ書き戻す。書き戻しの前の確認で範囲が変わっていたら `.changedSinceCommit` にする
  func restore(_ replaced: ReplacedSelection, expected: String, with original: String) async
    -> Result<SelectionReplacement, SelectionReplacementFailure>
  {
    let result = await replace(
      in: replaced.target, app: replaced.app, range: replaced.range, expected: expected,
      with: original)
    if case .failure(.selectionChanged) = result { return .failure(.changedSinceCommit) }
    return result
  }

  // MARK: - 文字列

  /// `value` の `range`（UTF-16 単位）の文字列。範囲が値の外か、文字（`Character`）の境界でない位置
  /// （サロゲートペア・結合文字・`\r\n` の途中など）を指すなら `nil`
  static func text(in value: String, at range: FieldSnapshot.Selection) -> String? {
    let utf16 = value.utf16
    guard range.location >= 0, range.length >= 0, range.location <= utf16.count - range.length
    else { return nil }
    let start = utf16.index(utf16.startIndex, offsetBy: range.location)
    let end = utf16.index(start, offsetBy: range.length)
    guard let lower = start.samePosition(in: value), let upper = end.samePosition(in: value) else {
      return nil
    }
    return String(value[lower..<upper])
  }
}
