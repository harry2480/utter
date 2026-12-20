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

  @Test("修飾キー単独の録音ショートカットは、種別だけを出し、どのキーかは出さない")
  func recordingModifierOnly() {
    let setting = GlobalShortcutSetting(modifierKey: .function, mode: .toggle)
    let active = ShortcutLogMessage.recordingShortcut(.active(setting))
    #expect(active.contains("登録しました"))
    #expect(active.contains("修飾キー単独"))
    #expect(active.contains("Toggle"))
    #expect(!active.contains(ShortcutNotation.display(setting)))
    #expect(!active.text.lowercased().contains("fn"))

    let missing = ShortcutLogMessage.recordingShortcut(
      .unavailable(setting, .eventTapUnavailable(.permissionMissing(.inputMonitoring))))
    #expect(missing.contains("登録できません"))
    #expect(missing.contains("入力監視の許可がない"))

    let failed = ShortcutLogMessage.recordingShortcut(
      .unavailable(setting, .eventTapUnavailable(.tapCreationFailed)))
    #expect(failed.contains("イベントタップを作成できない"))
  }

  @Test("Push-to-talk で使えない割当の理由にも、どのキーかは出さない")
  func recordingFunctionPushToTalk() {
    let setting = GlobalShortcutSetting(modifierKey: .function, mode: .pushToTalk)
    let message = ShortcutLogMessage.recordingShortcut(.unavailable(setting, .functionPushToTalk))
    #expect(message.contains("Push-to-talk で使えない"))
    #expect(!message.text.lowercased().contains("fn"))
  }

  @Test("通常のキーがない割当は、登録できなくても修飾キー単独として出す")
  func keylessCombinationIsModifierOnly() throws {
    let option = try #require(KeyCombination(modifierOnly: [.option]))
    let recording = ShortcutLogMessage.recordingShortcut(
      .unavailable(
        GlobalShortcutSetting(combination: option, mode: .toggle),
        .registrationFailed(.rejected(-9878))))
    #expect(recording.contains("修飾キー単独"))
    #expect(!recording.contains("キー組み合わせ"))

    let function = try #require(KeyCombination(modifierOnly: [.function]))
    let feature = ShortcutLogMessage.featureShortcut(
      bindingID: "translate", status: .unavailable(function, .sameAsRecording))
    #expect(feature.contains("修飾キー単独"))
    #expect(!feature.contains("Fn＋キー"))
  }

  @Test("通常のキー組み合わせの録音ショートカットは、登録の失敗の OSStatus を出し、キーは出さない")
  func recordingCombination() throws {
    let d = try #require(ShortcutKey(rawValue: "d"))
    let setting = GlobalShortcutSetting(
      combination: KeyCombination(key: d, modifiers: [.option, .command]), mode: .pushToTalk)
    let active = ShortcutLogMessage.recordingShortcut(.active(setting))
    #expect(active.contains("キー組み合わせ"))
    #expect(active.contains("Push-to-talk"))
    #expect(!active.contains(ShortcutNotation.display(setting)))
    #expect(!active.contains("D"))

    let rejected = ShortcutLogMessage.recordingShortcut(
      .unavailable(setting, .registrationFailed(.rejected(-9878))))
    #expect(rejected.contains("OSStatus -9878"))
    #expect(ShortcutLogMessage.recordingShortcut(.unassigned).contains("未割り当て"))
  }

  @Test("機能のショートカットは、機能の ID と種別・成否を出し、キーは出さない")
  func featureShortcut() throws {
    let j = try #require(ShortcutKey(rawValue: "j"))
    let chord = KeyCombination(key: j, modifiers: .function)
    let active = ShortcutLogMessage.featureShortcut(
      bindingID: FeatureShortcut.translationBindingID, status: .active(chord))
    #expect(active.contains(FeatureShortcut.translationBindingID))
    #expect(active.contains("Fn＋キー"))
    #expect(!active.contains(ShortcutNotation.display(chord)))
    #expect(!active.contains("J"))

    let missing = ShortcutLogMessage.featureShortcut(
      bindingID: FeatureShortcut.askBindingID,
      status: .unavailable(chord, .chordUnavailable(.permissionMissing)))
    #expect(missing.contains("登録できません"))
    #expect(missing.contains("アクセシビリティの許可がない"))
  }

  @Test(
    "機能のショートカットの使えない理由をそれぞれ出す",
    arguments: [
      (FeatureShortcutUnavailableReason.sameAsRecording, "録音と同じキー"),
      (.waitingForRecordingRelease, "手放すのを待っている"),
      (.invalid([]), "問題あり（0件）"),
      (.unsupported(.unsupportedKey), "扱えない組み合わせ"),
      (.registrationFailed(.alreadyRegistered), "登録済みとして失敗"),
      (.registrationFailed(.handlerUnavailable(-50)), "OSStatus -50"),
      (.chordUnavailable(.tapCreationFailed), "イベントタップを作成できない"),
      (.chordUnavailable(.alreadyRegistered), "同じ Fn＋キーを登録済み"),
    ])
  func featureReasons(reason: FeatureShortcutUnavailableReason, expected: String) throws {
    let e = try #require(ShortcutKey(rawValue: "e"))
    let shortcut = KeyCombination(key: e, modifiers: [.option, .command])
    let message = ShortcutLogMessage.featureShortcut(
      bindingID: FeatureShortcut.editModeBindingID, status: .unavailable(shortcut, reason))
    #expect(message.contains(expected))
    #expect(!message.contains(ShortcutNotation.display(shortcut)))
  }

  @Test("未割り当て・Esc の捕捉を使わない・無効で作ったタップも出す")
  func otherStates() {
    #expect(
      ShortcutLogMessage.featureShortcut(
        bindingID: FeatureShortcut.askBindingID, status: .unassigned
      )
      .contains("未割り当て"))
    #expect(ShortcutLogMessage.escapeCapture(.off).contains("使わない"))
    #expect(
      ShortcutLogMessage.tapCreated(
        mode: .filter, purpose: .escapeCapture, enabled: false, permissions: allGranted
      ).contains("有効=false"))
  }

  @Test("Esc の捕捉の状態を出す")
  func escapeCapture() {
    #expect(ShortcutLogMessage.escapeCapture(.ready).contains("準備できました"))
    #expect(
      ShortcutLogMessage.escapeCapture(.unavailable(.permissionMissing(.accessibility)))
        .contains("アクセシビリティの許可がない"))
  }

  @Test("使えない状態かどうかの判定（失敗をエラーの水準で残すのに使う）")
  func unavailability() {
    let setting = GlobalShortcutSetting(modifierKey: .function, mode: .toggle)
    #expect(GlobalShortcutStatus.unavailable(setting, .functionPushToTalk).isUnavailable)
    #expect(!GlobalShortcutStatus.active(setting).isUnavailable)
    #expect(EscapeCaptureStatus.unavailable(.tapCreationFailed).isUnavailable)
    #expect(!EscapeCaptureStatus.off.isUnavailable)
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
