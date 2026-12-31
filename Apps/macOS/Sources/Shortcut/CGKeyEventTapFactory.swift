import AppKit
import ApplicationServices
import CoreGraphics

/// CGEventTap によるイベントタップの作成（REC-01, REC-02。修飾キー単独は #390 で使う。Esc 捕捉はセッション中だけ）。
///
/// セッションのイベントタップをメインのランループに追加し、コールバックは MainActor で処理する。
/// listenOnly は入力監視、defaultTap はアクセシビリティの権限がないと作成に失敗する（HotkeyProbe の想定。人が実機で確かめる）。
/// イベントの内容は記録しない。作成の成否・許可の状態・OS による停止は `ShortcutLog` に残す
/// （許可は読むだけで、ここでは求めない）。
@MainActor
final class CGKeyEventTapFactory: KeyEventTapFactory {
  init() {}

  func makeTap(
    mode: KeyEventTapMode,
    purpose: KeyEventTapPurpose,
    events: Set<KeyTapEventKind>,
    enabled: Bool,
    handler: @escaping @MainActor (KeyTapEvent) -> Bool,
    onDisabled: @escaping @MainActor () -> Void
  ) -> (any KeyEventTap)? {
    let tap = CGKeyEventTap(
      mode: mode, purpose: purpose, handler: handler, onDisabled: onDisabled)
    guard tap.install(mode: mode, events: events, enabled: enabled) else { return nil }
    return tap
  }
}

@MainActor
final class CGKeyEventTap: KeyEventTap {
  private let mode: KeyEventTapMode
  private let purpose: KeyEventTapPurpose
  private let handler: @MainActor (KeyTapEvent) -> Bool
  private let onDisabled: @MainActor () -> Void
  private var port: CFMachPort?
  private var source: CFRunLoopSource?
  /// 最初のイベントを受け取ったか（キーが届いているかを1回だけログに残す）
  private var hasReceivedEvent = false
  /// 用途ごとの直前の作成の失敗。Fn＋キーは許可の確認のたび（約5秒ごと）に作り直すため、同じ失敗を繰り返し残さない
  private static var creationFailures = TapCreationFailureLogFilter()

  init(
    mode: KeyEventTapMode,
    purpose: KeyEventTapPurpose,
    handler: @escaping @MainActor (KeyTapEvent) -> Bool,
    onDisabled: @escaping @MainActor () -> Void
  ) {
    self.mode = mode
    self.purpose = purpose
    self.handler = handler
    self.onDisabled = onDisabled
  }

  isolated deinit {
    invalidate()
  }

  fileprivate func install(mode: KeyEventTapMode, events: Set<KeyTapEventKind>, enabled: Bool)
    -> Bool
  {
    // 作成の前に許可の状態を読む（失敗したときに、許可がないのか、許可はあるのに作れないのかを分ける）
    let permissions = EventTapPermissionSnapshot.current()
    let mask = events.reduce(CGEventMask(0)) { mask, kind in
      Self.eventTypes(for: kind).reduce(mask) { $0 | (CGEventMask(1) << $1.rawValue) }
    }
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: mode == .listen ? .listenOnly : .defaultTap,
        eventsOfInterest: mask,
        callback: keyEventTapCallback,
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      )
    else {
      if Self.creationFailures.shouldLog(permissions, for: purpose) {
        ShortcutLog.error(
          ShortcutLogMessage.tapCreationFailed(
            mode: mode, purpose: purpose, permissions: permissions))
      }
      return false
    }
    Self.creationFailures.succeeded(for: purpose)
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: enabled)
    self.port = port
    self.source = source
    ShortcutLog.notice(
      ShortcutLogMessage.tapCreated(
        mode: mode, purpose: purpose, enabled: enabled, permissions: permissions))
    return true
  }

  var isEnabled: Bool {
    guard let port else { return false }
    return CGEvent.tapIsEnabled(tap: port)
  }

  func setEnabled(_ enabled: Bool) {
    guard let port else { return }
    CGEvent.tapEnable(tap: port, enable: enabled)
  }

  func invalidate() {
    if let port {
      CGEvent.tapEnable(tap: port, enable: false)
      CFMachPortInvalidate(port)
    }
    if let source {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    }
    port = nil
    source = nil
  }

  fileprivate func dispatch(type: CGEventType, event: KeyTapEvent?) -> Bool {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      onDisabled()
      // 呼び出し側が再開したか（Esc の捕捉は待機中なら止めたまま）、許可の取り消しで外したかを残す
      let outcome = KeyEventTapDisabledOutcome(hasPort: port != nil, isEnabled: isEnabled)
      let message = ShortcutLogMessage.tapDisabled(
        mode: mode, purpose: purpose,
        cause: type == .tapDisabledByTimeout ? .timeout : .userInput,
        outcome: outcome, permissions: .current())
      if outcome.isExpected(for: purpose) {
        ShortcutLog.notice(message)
      } else {
        ShortcutLog.error(message)
      }
      return true
    default:
      // invalidate 後に届いたイベントと、対象外の種類は通す
      guard port != nil, let event else { return true }
      if !hasReceivedEvent {
        hasReceivedEvent = true
        ShortcutLog.notice(
          ShortcutLogMessage.firstEventReceived(mode: mode, purpose: purpose, kind: event.kind))
      }
      return handler(event)
    }
  }

  /// utter が送ったキー（Realtime Direct の Cmd+V など）か。利用者の操作ではないため、判定に使わずに通す。
  ///
  /// OS がタップを止めた通知はキーではないため、送信元によらず `false`（必ず処理する）。
  /// 自分のキーの処理中に止められた通知を通すだけにすると、タップが止まったままになり、ショートカットが反応しなくなる
  nonisolated static func isOwnKey(type: CGEventType, sourceProcessID: Int64, ownProcessID: Int64)
    -> Bool
  {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput: false
    default: sourceProcessID == ownProcessID
    }
  }

  fileprivate nonisolated static func kind(for type: CGEventType) -> KeyTapEventKind? {
    switch type {
    case .keyDown: .keyDown
    case .keyUp: .keyUp
    case .flagsChanged: .flagsChanged
    case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel: .pointer
    default: nil
    }
  }

  private static func eventTypes(for kind: KeyTapEventKind) -> [CGEventType] {
    switch kind {
    case .keyDown: [.keyDown]
    case .keyUp: [.keyUp]
    case .flagsChanged: [.flagsChanged]
    case .pointer: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
    }
  }
}

/// CGEventTap のコールバック。C の関数ポインタとして渡すため、状態を持たないグローバル関数にする。
private func keyEventTapCallback(
  proxy: CGEventTapProxy,
  type: CGEventType,
  event: CGEvent,
  userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
  // utter が送ったキーは判定に使わずに通す（タップの停止の通知は除く）。修飾キー単独のショートカットを押している
  // 間に送ると、他のキーとの組み合わせとみなされて録音を止められなくなる
  guard let userInfo,
    !CGKeyEventTap.isOwnKey(
      type: type, sourceProcessID: event.getIntegerValueField(.eventSourceUnixProcessID),
      ownProcessID: Int64(getpid()))
  else { return Unmanaged.passUnretained(event) }
  let tapEvent = CGKeyEventTap.kind(for: type).map { kind in
    // マウス操作は種類だけを渡す（位置・キーコードは読まない）
    kind == .pointer
      ? KeyTapEvent(kind: .pointer, keyCode: -1)
      : KeyTapEvent(
        kind: kind,
        keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
        flags: event.flags.rawValue,
        isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
      )
  }
  // ポインタは Sendable ではないため、アドレスの値として MainActor に渡す
  let address = UInt(bitPattern: userInfo)
  // タップのランループソースはメインのランループに追加しているので、ここはメインスレッドで呼ばれる。
  // userInfo のタップは invalidate（deinit を含む）でポートを外すまで生存する
  let passes = MainActor.assumeIsolated { () -> Bool in
    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return true }
    return Unmanaged<CGKeyEventTap>.fromOpaque(pointer).takeUnretainedValue()
      .dispatch(type: type, event: tapEvent)
  }
  return passes ? Unmanaged.passUnretained(event) : nil
}

extension EventTapPermissionSnapshot {
  /// いまの許可の状態を読む。ダイアログは出さない（CGRequestListenEventAccess 等は呼ばない）
  @MainActor
  static func current() -> EventTapPermissionSnapshot {
    EventTapPermissionSnapshot(
      inputMonitoring: CGPreflightListenEventAccess(), accessibility: AXIsProcessTrusted())
  }
}

/// 入力監視・アクセシビリティの確認と要求（PERM-01, PERM-02）。
///
/// 権限は utter のアプリに対して判定・要求される。許可の変更が起動中のプロセスに反映されるか
/// （再起動が必要か）は人が実機で確かめる。
@MainActor
final class SystemEventTapPermissions: EventTapPermissionChecking {
  init() {}

  func isGranted(_ permission: EventTapPermission) -> Bool {
    switch permission {
    case .inputMonitoring: CGPreflightListenEventAccess()
    case .accessibility: AXIsProcessTrusted()
    }
  }

  func request(_ permission: EventTapPermission) {
    switch permission {
    case .inputMonitoring:
      // ダイアログを出すのは初回だけ。拒否済みなら何も出ないため、システム設定の該当画面を開く
      if !CGRequestListenEventAccess() {
        openSettings("Privacy_ListenEvent")
      }
    case .accessibility:
      // kAXTrustedCheckOptionPrompt の実体の文字列。C のグローバル変数は Swift 6 で並行安全でないため直接使わない
      let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      if !AXIsProcessTrustedWithOptions(options) {
        openSettings("Privacy_Accessibility")
      }
    }
  }

  private func openSettings(_ anchor: String) {
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    else { return }
    NSWorkspace.shared.open(url)
  }
}
