import Testing
import UtterCore

/// 録音ショートカットの結線（`ShortcutCoordinator`）。設定画面・初回セットアップでショートカットを記録している間は、
/// 保存済みの録音ショートカットで録音を始めない（#390）。
@MainActor
struct ShortcutCoordinatorTests {
  @MainActor
  final class Rig {
    let registrar = StubHotKeyRegistrar()
    let taps = StubKeyEventTapFactory()
    var phase: SessionPhase = .idle
    var isRecordingShortcut = false
    private(set) var commands: [ShortcutCommand] = []
    private(set) var shortcuts: ShortcutCoordinator!

    convenience init(mode: ShortcutTriggerMode) throws {
      let combination = try #require(ShortcutNotation.parse("ctrl+option+k"))
      self.init(setting: GlobalShortcutSetting(combination: combination, mode: mode))
    }

    init(setting: GlobalShortcutSetting) {
      let permissions = StubEventTapPermissions()
      permissions.granted = [.inputMonitoring]
      shortcuts = ShortcutCoordinator(
        setting: setting,
        registrar: registrar,
        currentPhase: { [unowned self] in phase },
        perform: { [unowned self] command in
          commands.append(command)
          if command == .startRecording { phase = .recording }
          if command == .stopRecording { phase = .idle }
        },
        tapFactory: taps, permissions: permissions,
        systemShortcuts: { [] },
        isRecordingShortcut: { [unowned self] in isRecordingShortcut })
    }
  }

  @Test("REC-02, #390: 記録中は、録音ショートカットを押しても録音を始めない", arguments: ShortcutTriggerMode.allCases)
  func doesNotStartWhileRecordingShortcut(mode: ShortcutTriggerMode) throws {
    let rig = try Rig(mode: mode)
    rig.isRecordingShortcut = true

    rig.registrar.send(.pressed)
    rig.registrar.send(.released)

    #expect(!rig.commands.contains(.startRecording))
  }

  @Test(
    "REC-02, #390: 記録中は、修飾キー単独（イベントタップ）を押して離しても録音を始めない",
    arguments: ShortcutTriggerMode.allCases)
  func modifierOnlyDoesNotStartWhileRecordingShortcut(mode: ShortcutTriggerMode) throws {
    let rig = Rig(setting: GlobalShortcutSetting(modifierKey: .rightOption, mode: mode))
    let tap = try #require(rig.taps.live(.listen))
    rig.isRecordingShortcut = true

    tap.send(flagsChanged(.rightOption, down: true))
    tap.send(flagsChanged(.rightOption, down: false))
    #expect(!rig.commands.contains(.startRecording))

    // 記録を終えた後は始める
    rig.isRecordingShortcut = false
    tap.send(flagsChanged(.rightOption, down: true))
    tap.send(flagsChanged(.rightOption, down: false))
    #expect(rig.commands.contains(.startRecording))
  }

  @Test("REC-02, #390: 記録を終えた後は、録音ショートカットで録音を始める")
  func startsAfterRecordingShortcutEnds() throws {
    let rig = try Rig(mode: .toggle)
    rig.isRecordingShortcut = true
    rig.registrar.send(.pressed)
    rig.registrar.send(.released)

    rig.isRecordingShortcut = false
    rig.registrar.send(.pressed)

    #expect(rig.commands == [.startRecording])
  }

  @Test("REC-02, #390: 録音中に記録を始めても、録音ショートカットで止められる")
  func stopsWhileRecordingShortcut() throws {
    let rig = try Rig(mode: .toggle)
    rig.registrar.send(.pressed)
    rig.registrar.send(.released)

    rig.isRecordingShortcut = true
    rig.registrar.send(.pressed)

    #expect(rig.commands == [.startRecording, .stopRecording])
  }

  @Test("REC-02, #390: 記録中のモニターの数を数え、すべて終われば記録中でなくなる")
  func activityCountsMonitors() {
    let before = ShortcutRecordingActivity.isActive
    ShortcutRecordingActivity.begin {}
    ShortcutRecordingActivity.begin {}
    ShortcutRecordingActivity.end()
    #expect(ShortcutRecordingActivity.isActive)
    ShortcutRecordingActivity.end()
    #expect(ShortcutRecordingActivity.isActive == before)
  }
}
