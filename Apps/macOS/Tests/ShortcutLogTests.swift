import Testing
import UtterCore

/// グローバルショートカットの診断ログの文言（`ShortcutLogMessage`）。
/// 原因を絞るのに要る種類・成否・許可の真偽が入り、割り当てたキーが入らないことを確かめる。
@Suite("ShortcutLogMessage")
struct ShortcutLogTests {
  private let allGranted = EventTapPermissionSnapshot(inputMonitoring: true, accessibility: true)
  private let noneGranted = EventTapPermissionSnapshot(
    inputMonitoring: false, accessibility: false)

  @Test("タップを作れず許可もないときは、足りない許可を出す。許可は付いているのに作れないときは、そのことを分けて出す")
  func tapCreationFailedWithoutPermission() {
    let listen = ShortcutLogMessage.tapCreationFailed(
      mode: .listen, purpose: .modifierOnly, permissions: noneGranted)
    #expect(listen.contains("入力監視の許可がない"))
    let filter = ShortcutLogMessage.tapCreationFailed(
      mode: .filter, purpose: .functionChord, permissions: noneGranted)
    #expect(filter.contains("Fn＋キー/defaultTap"))
    #expect(filter.contains("アクセシビリティの許可がない"))

    let granted = ShortcutLogMessage.tapCreationFailed(
      mode: .listen, purpose: .modifierOnly, permissions: allGranted)
    #expect(granted.contains("許可は付いているが作成できない"))
    #expect(!granted.contains("の許可がない"))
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
    // 登録できないときのログにも、割り当てたキーは出さない
    #expect(!missing.contains(ShortcutNotation.display(chord)))
    #expect(!missing.contains("J"))
  }
}

/// タップを作れなかったときのログのまとめ（`TapCreationFailureLogFilter`）
@Suite("TapCreationFailureLogFilter")
struct TapCreationFailureLogFilterTests {
  private let granted = EventTapPermissionSnapshot(inputMonitoring: true, accessibility: true)
  private let missing = EventTapPermissionSnapshot(inputMonitoring: false, accessibility: true)

  @Test("同じ用途・同じ許可の状態の失敗は1回だけ記録し、許可が変われば記録し直す。用途ごとに分けて数え、作れたら忘れる")
  func logsOncePerPermissions() {
    var filter = TapCreationFailureLogFilter()
    func log(_ permissions: EventTapPermissionSnapshot, _ purpose: KeyEventTapPurpose) -> Bool {
      filter.shouldLog(permissions, for: purpose)
    }
    #expect(log(missing, .functionChord))
    #expect(!log(missing, .functionChord))
    #expect(log(granted, .functionChord))
    #expect(!log(granted, .functionChord))

    // 用途ごとに分けて数える（Fn＋キーで記録済みの許可の状態でも、ほかの用途では記録する）
    #expect(log(granted, .modifierOnly))
    #expect(log(granted, .escapeCapture))

    // 作れたら忘れ、次の失敗は同じ許可の状態でも記録する
    #expect(!log(granted, .modifierOnly))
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
