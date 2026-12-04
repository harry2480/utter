import Testing
import UtterCore

/// 録音ショートカットの結線（`ShortcutCoordinator`）。設定画面・初回セットアップでショートカットを記録している間は、
/// 保存済みの録音ショートカットで録音を始めない（#390）。
@MainActor
struct ShortcutCoordinatorTests {
  @MainActor
  final class Rig {
    let registrar = StubHotKeyRegistrar()
    var phase: SessionPhase = .idle
    var isRecordingShortcut = false
    private(set) var commands: [ShortcutCommand] = []
    private(set) var shortcuts: ShortcutCoordinator!

    init(mode: ShortcutTriggerMode) throws {
      let combination = try #require(ShortcutNotation.parse("ctrl+option+k"))
      shortcuts = ShortcutCoordinator(
        setting: GlobalShortcutSetting(combination: combination, mode: mode),
        registrar: registrar,
        currentPhase: { [unowned self] in phase },
        perform: { [unowned self] command in
          commands.append(command)
          if command == .startRecording { phase = .recording }
          if command == .stopRecording { phase = .idle }
        },
        tapFactory: StubKeyEventTapFactory(), permissions: StubEventTapPermissions(),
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
    ShortcutRecordingActivity.begin()
    ShortcutRecordingActivity.begin()
    ShortcutRecordingActivity.end()
    #expect(ShortcutRecordingActivity.isActive)
    ShortcutRecordingActivity.end()
    #expect(ShortcutRecordingActivity.isActive == before)
  }
}
