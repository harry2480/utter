import Testing
import UtterCore

/// グローバルショートカットの診断ログの文言（`ShortcutLogMessage`）。
/// 原因を絞るのに要る種類・成否・許可の真偽が入り、割り当てたキーが入らないことを確かめる。
@Suite("ShortcutLogMessage")
struct ShortcutLogTests {
  private let allGranted = EventTapPermissionSnapshot(inputMonitoring: true, accessibility: true)
  private let noneGranted = EventTapPermissionSnapshot(
    inputMonitoring: false, accessibility: false)

  @Test("タップの作成の成功は、種類・有効か・許可の状態を出す")
  func tapCreated() {
    let message = ShortcutLogMessage.tapCreated(
      mode: .listen, purpose: .modifierOnly, enabled: true,
      permissions: EventTapPermissionSnapshot(inputMonitoring: true, accessibility: false))
    #expect(message.contains("修飾キー単独/listenOnly"))
    #expect(message.contains("有効=true"))
    #expect(message.contains("入力監視=true"))
    #expect(message.contains("アクセシビリティ=false"))
  }

  @Test("タップを作れず許可もないときは、足りない許可を出す")
  func tapCreationFailedWithoutPermission() {
    let listen = ShortcutLogMessage.tapCreationFailed(
      mode: .listen, purpose: .modifierOnly, permissions: noneGranted)
    #expect(listen.contains("入力監視の許可がない"))
    let filter = ShortcutLogMessage.tapCreationFailed(
      mode: .filter, purpose: .functionChord, permissions: noneGranted)
    #expect(filter.contains("Fn＋キー/defaultTap"))
    #expect(filter.contains("アクセシビリティの許可がない"))
  }

  @Test("許可は付いているのにタップを作れないときは、そのことを分けて出す")
  func tapCreationFailedWithPermission() {
    let message = ShortcutLogMessage.tapCreationFailed(
      mode: .listen, purpose: .modifierOnly, permissions: allGranted)
    #expect(message.contains("許可は付いているが作成できない"))
    #expect(!message.contains("の許可がない"))
  }

  @Test(
    "OS がタップを止めたときは、理由と再開したかを出す",
    arguments: [
      (KeyEventTapDisabledCause.timeout, KeyEventTapDisabledOutcome.reenabled, "タイムアウト", "再開しました"),
      (.userInput, .stillDisabled, "利用者の入力", "止まったままです"),
      (.timeout, .removed, "タイムアウト", "タップを外しました"),
    ])
  func tapDisabled(
    cause: KeyEventTapDisabledCause, outcome: KeyEventTapDisabledOutcome, causeText: String,
    outcomeText: String
  ) {
    let message = ShortcutLogMessage.tapDisabled(
      mode: .filter, purpose: .functionChord, cause: cause, outcome: outcome,
      permissions: allGranted)
    #expect(message.contains(causeText))
    #expect(message.contains(outcomeText))
    #expect(message.contains("入力監視=true"))
  }

  @Test("最初のイベントは種類だけを出す")
  func firstEventReceived() {
    let message = ShortcutLogMessage.firstEventReceived(
      mode: .filter, purpose: .escapeCapture, kind: .flagsChanged)
    #expect(message.contains("Esc の捕捉/defaultTap"))
    #expect(message.contains("flagsChanged"))
  }

  @Test("待機中の Esc の捕捉が止まったままなのは想定どおりと書き添える")
  func escapeTapStillDisabled() {
    let message = ShortcutLogMessage.tapDisabled(
      mode: .filter, purpose: .escapeCapture, cause: .timeout, outcome: .stillDisabled,
      permissions: allGranted)
    #expect(message.contains("想定どおり"))
  }

  @Test(
    "停止後の状態は、外したかを先に見て決める",
    arguments: [
      (false, true, KeyEventTapDisabledOutcome.removed),
      (false, false, .removed),
      (true, true, .reenabled),
      (true, false, .stillDisabled),
    ])
  func disabledOutcome(hasPort: Bool, isEnabled: Bool, expected: KeyEventTapDisabledOutcome) {
    #expect(KeyEventTapDisabledOutcome(hasPort: hasPort, isEnabled: isEnabled) == expected)
  }

  @Test("止まったままを想定どおりとするのは Esc の捕捉だけで、外したのはどれも想定外")
  func disabledOutcomeExpectation() {
    #expect(KeyEventTapDisabledOutcome.reenabled.isExpected(for: .modifierOnly))
    #expect(KeyEventTapDisabledOutcome.stillDisabled.isExpected(for: .escapeCapture))
    #expect(!KeyEventTapDisabledOutcome.stillDisabled.isExpected(for: .modifierOnly))
    #expect(!KeyEventTapDisabledOutcome.stillDisabled.isExpected(for: .functionChord))
    #expect(!KeyEventTapDisabledOutcome.removed.isExpected(for: .escapeCapture))
  }

  @Test("無効で作ったタップも出す")
  func disabledTap() {
    #expect(
      ShortcutLogMessage.tapCreated(
        mode: .filter, purpose: .escapeCapture, enabled: false, permissions: allGranted
      ).contains("有効=false"))
  }
}

/// タップを作れなかったときのログのまとめ（`TapCreationFailureLogFilter`）
@Suite("TapCreationFailureLogFilter")
struct TapCreationFailureLogFilterTests {
  private let granted = EventTapPermissionSnapshot(inputMonitoring: true, accessibility: true)
  private let missing = EventTapPermissionSnapshot(inputMonitoring: false, accessibility: true)

  @Test("同じ用途・同じ許可の状態の失敗は1回だけ記録し、許可が変われば記録し直す")
  func logsOncePerPermissions() {
    var filter = TapCreationFailureLogFilter()
    func log(_ permissions: EventTapPermissionSnapshot, _ purpose: KeyEventTapPurpose) -> Bool {
      filter.shouldLog(permissions, for: purpose)
    }
    #expect(log(missing, .functionChord))
    #expect(!log(missing, .functionChord))
    #expect(log(granted, .functionChord))
    #expect(!log(granted, .functionChord))
  }

  @Test("用途ごとに分けて数える")
  func separatesPurposes() {
    var filter = TapCreationFailureLogFilter()
    func log(_ permissions: EventTapPermissionSnapshot, _ purpose: KeyEventTapPurpose) -> Bool {
      filter.shouldLog(permissions, for: purpose)
    }
    #expect(log(missing, .functionChord))
    #expect(log(missing, .modifierOnly))
    #expect(log(missing, .escapeCapture))
  }

  @Test("作れたら忘れ、次の失敗は同じ許可の状態でも記録する")
  func forgetsAfterSuccess() {
    var filter = TapCreationFailureLogFilter()
    func log(_ permissions: EventTapPermissionSnapshot, _ purpose: KeyEventTapPurpose) -> Bool {
      filter.shouldLog(permissions, for: purpose)
    }
    #expect(log(granted, .modifierOnly))
    filter.succeeded(for: .modifierOnly)
    #expect(log(granted, .modifierOnly))
  }
}

extension ShortcutLogLine {
  /// テストで文言に含まれるかを見る
  fileprivate func contains(_ other: String) -> Bool {
    text.contains(other)
  }
}
