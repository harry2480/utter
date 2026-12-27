import Carbon.HIToolbox
import Testing
import UtterCore

/// コントローラーと Stub、受け取ったセッション操作をまとめたテスト用の組み立て。
@MainActor
final class Harness {
  let registrar = StubHotKeyRegistrar()
  let taps = StubKeyEventTapFactory()
  let permissions = StubEventTapPermissions()
  var systemShortcuts: [ShortcutBinding] = []
  var phase: SessionPhase = .idle
  private(set) var commands: [ShortcutCommand] = []
  private(set) var systemShortcutLoads = 0
  private(set) var controller: GlobalShortcutController!

  init(capabilities: ShortcutCapabilities = .keyCombinationsOnly) {
    controller = GlobalShortcutController(
      registrar: registrar,
      tapFactory: taps,
      permissions: permissions,
      capabilities: capabilities,
      systemShortcuts: { [unowned self] in
        systemShortcutLoads += 1
        return systemShortcuts
      },
      currentPhase: { [unowned self] in phase },
      perform: { [unowned self] command in
        commands.append(command)
        // 録音の結線の代わりに、状態機械と同じ遷移をする
        switch command {
        case .startRecording: phase = .recording
        case .stopRecording: phase = .recognizing
        case .cancelSession: phase = .idle
        // 確かめるだけで、状態は変えない
        case .confirmCancel: break
        }
      }
    )
  }
}

func setting(_ text: String, _ mode: ShortcutTriggerMode = .toggle) throws
  -> GlobalShortcutSetting
{
  GlobalShortcutSetting(combination: try #require(ShortcutNotation.parse(text)), mode: mode)
}

@MainActor
struct GlobalShortcutControllerTests {
  @Test("PERM-01: 既定（修飾キー単独・Esc 捕捉とも無効）ではイベントタップを作らず、権限も確かめない")
  func keyCombinationsOnlyCreatesNoTap() throws {
    let harness = Harness()
    harness.controller.apply(try setting("ctrl+option+k", .pushToTalk))
    harness.registrar.send(.pressed)
    harness.controller.refreshPermissions()
    #expect(!harness.controller.usesEventTaps)
    #expect(harness.taps.created.isEmpty)
    #expect(harness.permissions.checked.isEmpty)
    #expect(harness.controller.escapeStatus == .off)
  }

  @Test("REC-01: 通常のキー組み合わせを登録する")
  func registers() throws {
    let harness = Harness()
    let target = try setting("ctrl+option+k")
    #expect(harness.controller.apply(target) == .active(target))
    #expect(
      Array(harness.registrar.registered.values)
        == [
          CarbonHotKeySpec(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey))
        ])
  }

  @Test("REC-01: 割当を置き換えると前の登録を解除する。nil で解除だけする")
  func replaces() throws {
    let harness = Harness()
    harness.controller.apply(try setting("ctrl+option+k"))
    let firstID = try #require(harness.registrar.registered.keys.first)
    harness.controller.apply(try setting("cmd+shift+f5"))
    #expect(harness.registrar.unregisteredIDs == [firstID])
    #expect(
      Array(harness.registrar.registered.values)
        == [CarbonHotKeySpec(keyCode: UInt32(kVK_F5), modifiers: UInt32(cmdKey | shiftKey))])

    #expect(harness.controller.apply(nil) == .unassigned)
    #expect(harness.registrar.registered.isEmpty)
  }

  @Test("REC-02: 有効なシステムのショートカットと重なる組み合わせは登録しない")
  func rejectsSystemConflict() throws {
    let harness = Harness()
    let target = try setting("cmd+space")
    harness.systemShortcuts = [
      ShortcutBinding(
        id: "system.index.0", combination: KeyCombination(key: .space, modifiers: .command))
    ]
    #expect(
      harness.controller.apply(target)
        == .unavailable(
          target, .invalid([.conflict(bindingID: "system.index.0", kind: .identical)])))
    #expect(harness.registrar.registered.isEmpty)
  }

  @Test("REC-02: RegisterEventHotKey で扱えない組み合わせは登録しない")
  func rejectsUnsupported() throws {
    let harness = Harness()
    let target = try setting("fn+f5")
    #expect(
      harness.controller.apply(target) == .unavailable(target, .unsupported(.functionModifier)))
    #expect(harness.registrar.registered.isEmpty)
  }

  @Test("REC-02: 他アプリの排他登録との競合を登録失敗として返す。前の登録は残さない")
  func registrationFailure() throws {
    let harness = Harness()
    harness.controller.apply(try setting("ctrl+option+k"))
    harness.registrar.nextFailure = .alreadyRegistered
    let target = try setting("ctrl+option+j")
    #expect(
      harness.controller.apply(target)
        == .unavailable(target, .registrationFailed(.alreadyRegistered)))
    #expect(harness.registrar.registered.isEmpty)
  }

  @Test("REC-06: 設定でキャンセルの確認を選ぶと、認識中の押下で確かめる。既定は何もしない")
  func pressWhileProcessing() throws {
    let ignoring = Harness()
    ignoring.controller.apply(try setting("ctrl+option+k"))
    ignoring.registrar.send(.pressed)
    ignoring.registrar.send(.pressed)
    #expect(ignoring.phase == .recognizing)
    ignoring.registrar.send(.pressed)
    #expect(ignoring.commands == [.startRecording, .stopRecording])

    let confirming = Harness()
    var target = try setting("ctrl+option+k")
    target.pressWhileProcessing = .confirmCancel
    confirming.controller.apply(target)
    confirming.registrar.send(.pressed)
    confirming.registrar.send(.pressed)
    confirming.registrar.send(.pressed)
    #expect(confirming.commands == [.startRecording, .stopRecording, .confirmCancel])
    #expect(confirming.phase == .recognizing)
  }

  // MARK: 設定画面の変更（update）

  @Test("REC-02: 同じ割当なら登録し直さず、登録失敗の表示もそのまま残す")
  func updateWithSameSettingKeepsRegistration() throws {
    let harness = Harness()
    let target = try setting("ctrl+option+k")
    harness.registrar.nextFailure = .alreadyRegistered
    let failed = harness.controller.apply(target)
    harness.controller.update(target)
    #expect(harness.controller.status == failed)
    #expect(harness.registrar.registered.isEmpty)
    #expect(harness.systemShortcutLoads == 1)
  }

  @Test("REC-02: セッション中に割当が変わったら、待機に戻ってから登録し直す（押下中の Push-to-talk を保つ）")
  func updateDuringSessionWaitsForIdle() throws {
    let harness = Harness()
    let original = try setting("ctrl+option+k", .pushToTalk)
    harness.controller.apply(original)
    harness.registrar.send(.pressed)
    #expect(harness.phase == .recording)

    let target = try setting("ctrl+option+j", .toggle)
    harness.controller.update(target)
    harness.controller.sessionPhaseDidChange()
    #expect(harness.controller.status == .active(original))
    #expect(harness.registrar.unregisteredIDs.isEmpty)

    // 押下中の Push-to-talk は元の割当のまま、解放で停止する
    harness.registrar.send(.released)
    #expect(harness.commands == [.startRecording, .stopRecording])
    harness.controller.sessionPhaseDidChange()
    #expect(harness.controller.status == .active(original))

    harness.phase = .idle
    harness.controller.sessionPhaseDidChange()
    #expect(harness.controller.status == .active(target))
    #expect(harness.registrar.unregisteredIDs.count == 1)
  }
}

struct HotKeyEventTranslatorTests {
  @Test("REC-01: 押下・解放を ShortcutInterpreter の入力に変換する。押下を受けていない解放は捨てる")
  func translates() {
    var translator = HotKeyEventTranslator()
    #expect(translator.translate(.released) == nil)
    #expect(translator.translate(.pressed) == .shortcutPressed(isRepeat: false))
    #expect(translator.translate(.pressed) == .shortcutPressed(isRepeat: false))
    #expect(translator.translate(.released) == .shortcutReleased)
    #expect(translator.translate(.released) == nil)
  }
}
