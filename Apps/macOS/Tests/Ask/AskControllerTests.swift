import Foundation
import Testing
import UtterAI
import UtterCore

/// 聞くパネルの開始と調停（ASK-01, #446）
@MainActor
struct AskControllerTests {
  private static let target = InsertionTargetID(rawValue: "asked")
  private let gate = StubEditModeSessionGate()
  private let presenter = StubAskPresenter()
  private let sender = StubAskRequestSender()
  private let inserter = StubAskInserter()
  private let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: AskControllerTests.target, app: "com.example.chat", secureField: .off)
    ],
    recorded: AskControllerTests.target)

  private func controller(
    arbiter: PanelFeatureArbiter,
    field: FakeTextField = FakeTextField(
      value: "", selection: FieldSnapshot.Selection(location: 0, length: 0))
  ) -> AskController {
    let log = InsertionLog()
    let coordinator = AskCoordinator(
      inspector: inspector, insertionTarget: inspector,
      field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log), presenter: presenter,
      sender: sender, history: StubAskHistory(), appNaming: StubAskAppNaming(),
      clipboard: StubAskClipboard(), inserter: inserter, translationAvailability: { .available })
    return AskController(coordinator: coordinator, arbiter: arbiter, presenter: presenter)
  }

  @Test("ASK-09: 翻訳へ渡すときは、聞くの調停を終えてから渡すため、翻訳を始められる")
  func translationHandoffReleasesArbiter() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(
      arbiter: arbiter,
      field: FakeTextField(
        value: "Hello. Thanks.", selection: FieldSnapshot.Selection(location: 7, length: 7)))
    var began: PanelFeatureArbiter.Denial?? = .none
    controller.coordinator.onTranslate = { _ in began = .some(arbiter.begin(.translation)) }
    controller.begin()
    controller.coordinator.attachSelection()

    controller.coordinator.translateSelection()

    #expect(began == .some(nil))
    #expect(arbiter.active == .translation)
    #expect(!controller.isOpen)
  }

  @Test("ASK-11: ショートカットで開くと、前面のアプリの選択テキストを添える（設定は要らない）")
  func shortcutAttachesSelection() {
    let controller = controller(
      arbiter: PanelFeatureArbiter(gate: gate),
      field: FakeTextField(
        value: "Hello. Thanks.", selection: FieldSnapshot.Selection(location: 7, length: 7)))

    controller.toggle()

    #expect(controller.isOpen)
    #expect(
      controller.coordinator.content?.attachments == [
        AskAttachment(kind: .selection, text: "Thanks.")
      ])
    #expect(controller.coordinator.content?.showsQuickQuestions == true)
  }

  @Test("ASK-11: ショートカットで開いたとき選択がなければ、何も添えず理由も出さない")
  func shortcutWithoutSelectionIsQuiet() {
    let controller = controller(arbiter: PanelFeatureArbiter(gate: gate))

    controller.toggle()

    #expect(controller.isOpen)
    #expect(controller.coordinator.content?.attachments.isEmpty == true)
    #expect(controller.coordinator.content?.attachmentProblem == nil)
    #expect(controller.coordinator.content?.showsQuickQuestions == false)
  }

  @Test("ASK-11, ASK-04: 前面がパスワード欄なら、ショートカットで開こうとしても開かず、選択を読まない")
  func shortcutDoesNotReadSensitiveInput() {
    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: "com.example.chat", secureField: .on)
    ]
    let controller = controller(
      arbiter: PanelFeatureArbiter(gate: gate),
      field: FakeTextField(
        value: "secret", selection: FieldSnapshot.Selection(location: 0, length: 6)))

    controller.toggle()

    #expect(!controller.isOpen)
    #expect(controller.coordinator.content == nil)
    #expect(presenter.notices == [.sensitiveInput])
  }

  @Test("ASK-01: 録音・整形・Edit Mode の進行中は開かず、通知だけ出す")
  func sessionBusy() {
    gate.isIdle = false
    let controller = controller(arbiter: PanelFeatureArbiter(gate: gate))

    controller.begin()

    #expect(presenter.notices == [.sessionInProgress])
    #expect(!controller.isOpen)
    #expect(presenter.panels.isEmpty)
  }

  @Test("ASK-01: 翻訳のパネルを開いている間は開かない")
  func translationOpen() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    #expect(arbiter.begin(.translation) == nil)
    let controller = controller(arbiter: arbiter)

    controller.begin()

    #expect(presenter.notices == [.otherPanelOpen])
    #expect(!controller.isOpen)
    #expect(arbiter.active == .translation)
  }

  @Test("ASK-01: 開くと録音を止めたままにし、閉じると録音を再開する。開いている間にもう一度押すと閉じる")
  func togglesAndReleasesArbiter() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.toggle()
    #expect(controller.isOpen)
    #expect(arbiter.active == .ask)
    #expect(gate.resumeCount == 0)

    controller.toggle()
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
    #expect(gate.resumeCount == 1)
  }

  @Test("ASK-01: 外を押して後ろへ下がっている間にもう一度押すと、閉じずに最前面に戻す。次に押すと閉じる")
  func toggleBringsLoweredPanelToFront() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)
    controller.toggle()

    presenter.panelLowered = true
    controller.toggle()
    #expect(controller.isOpen)
    #expect(presenter.events.last == .bringToFront)
    #expect(arbiter.active == .ask)

    controller.toggle()
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
  }

  @Test("ASK-04: 前面がパスワード欄で開かなかったら、調停も終える")
  func releasesWhenSensitive() {
    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: "com.example.chat", secureField: .on)
    ]
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.begin()

    #expect(presenter.notices == [.sensitiveInput])
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
    #expect(gate.resumeCount == 1)
  }

  @Test("ASK-05: 回答を入れている途中にメニューで閉じても調停を終えず、入れ終えたときに一度だけ終える")
  func closeWhileInsertingKeepsArbiter() async {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)
    controller.begin()
    #expect(controller.coordinator.ask("説明して"))
    await controller.coordinator.waitForAnswer()
    inserter.holdsInsertion = true

    let insertion = Task { _ = await controller.coordinator.insertAnswer(at: 0) }
    while inserter.inserted.isEmpty { await Task.yield() }
    // メニューの「聞くパネルを閉じる」
    controller.coordinator.close()
    #expect(arbiter.active == .ask)
    #expect(gate.resumeCount == 0)
    // 入れている途中は開き直せない
    controller.begin()
    #expect(presenter.notices.last == .otherPanelOpen)

    inserter.releaseInsertion()
    await insertion.value
    #expect(arbiter.active == nil)
    #expect(gate.resumeCount == 1)
    #expect(!controller.isOpen)

    // 入れ終えた後に開き直した会話の調停は、古い挿入で終わらない
    controller.begin()
    #expect(controller.isOpen)
    #expect(arbiter.active == .ask)
  }

  @Test("ASK-01: 開いている間は翻訳を始めない")
  func blocksTranslation() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.begin()

    #expect(arbiter.begin(.translation) == .featureActive(.ask))
  }
}
