import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// 気軽に聞くのアプリ側の流れ（2.9節 ASK-01・03〜08・10, #446）。AX・パネル・クラウド AI・履歴は Stub に置き換え、ネットワークに出ない
@MainActor
struct AskCoordinatorTests {
  private static let target = InsertionTargetID(rawValue: "asked")
  private static let app = "com.example.chat"
  /// 「Hello. Thanks.」の「Thanks.」（UTF-16 で 7〜13）を選択した入力欄
  private static let value = "Hello. Thanks."
  private static let selected = FieldSnapshot.Selection(location: 7, length: 7)

  let log = InsertionLog()
  let field = FakeTextField(
    value: AskCoordinatorTests.value, selection: AskCoordinatorTests.selected)
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: AskCoordinatorTests.target, app: AskCoordinatorTests.app, secureField: .off)
    ],
    recorded: AskCoordinatorTests.target)
  /// 挿入先の記録（`inserter` と同じ入力欄の識別子）。選択の読み取りとは別のもの
  let insertionTarget = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: AskCoordinatorTests.target, app: AskCoordinatorTests.app, secureField: .off)
    ],
    recorded: AskCoordinatorTests.target)
  let permissions = StubPermissions()
  let presenter = StubAskPresenter()
  let sender = StubAskRequestSender()
  let history = StubAskHistory()
  let clipboard = StubAskClipboard()
  let inserter = StubAskInserter()
  let clock: StubClock
  let selectionField: StubEditField

  init() {
    clock = StubClock(log: log)
    selectionField = StubEditField(field: field, target: Self.target, log: log)
  }

  private func coordinator(
    translation: @escaping @MainActor () -> AskTranslationAvailability = { .available }
  ) -> AskCoordinator {
    AskCoordinator(
      inspector: inspector, insertionTarget: insertionTarget, field: selectionField,
      permissions: permissions, clock: clock,
      presenter: presenter, sender: sender, history: history, appNaming: StubAskAppNaming(),
      clipboard: clipboard, inserter: inserter, translationAvailability: translation)
  }

  /// 前面をパスワード欄にする
  private func makeFrontSecure() {
    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)
    ]
  }

  /// 回答を返す出来事
  private static func answer(_ text: String) -> [AskEvent] {
    [.partial(String(text.prefix(1))), .finished(AskAnswer(text: text, usage: nil))]
  }

  /// 開いて質問し、回答が届き終わるまで待つ
  private func asked(_ coordinator: AskCoordinator, _ question: String = "説明して") async {
    if !coordinator.isOpen { #expect(coordinator.begin() == nil) }
    #expect(coordinator.ask(question))
    await coordinator.waitForAnswer()
  }

  // MARK: 翻訳へ渡す（ASK-09, #447）

  @Test("ASK-09: 選択テキストを添えていなければ、翻訳へ渡すボタンを出さず、押しても渡さない")
  func translationHiddenWithoutSelection() {
    let coordinator = coordinator()
    var handoffs = 0
    coordinator.onTranslate = { _ in handoffs += 1 }
    coordinator.begin()
    coordinator.attachClipboard()

    #expect(coordinator.content?.translation == nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)
    #expect(coordinator.isOpen)
  }

  @Test(
    "ASK-09: 翻訳がオフ・翻訳の同意がなければ、渡せない理由を出し、押しても閉じず渡さない",
    arguments: [AskTranslationAvailability.disabled, .consentNotGranted])
  func translationUnavailable(_ availability: AskTranslationAvailability) {
    let coordinator = coordinator(translation: { availability })
    var handoffs = 0
    coordinator.onTranslate = { _ in handoffs += 1 }
    coordinator.begin()
    coordinator.attachSelection()

    #expect(coordinator.content?.translation == availability)
    #expect(AskMessage.text(for: availability) != nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)
    #expect(coordinator.isOpen)
  }

  @Test("ASK-09: 開いている間に翻訳をオンにしたら、押したときに読み直して渡す")
  func translationAvailabilityReadOnPress() {
    let availability = TranslationAvailabilityBox()
    let coordinator = coordinator(translation: { availability.value })
    var handoffs: [TranslationHandoff] = []
    coordinator.onTranslate = { handoffs.append($0) }
    coordinator.begin()
    coordinator.attachSelection()
    #expect(coordinator.content?.translation == .disabled)

    availability.value = .available
    coordinator.translateSelection()

    #expect(handoffs.count == 1)
  }

  @Test("ASK-09: 聞くパネルを閉じて調停を終えてから、添えたときの入力欄・範囲・文を翻訳へ渡す。聞く側からは送らない")
  func handsSelectionToTranslation() {
    let coordinator = coordinator()
    var order: [String] = []
    var handoff: TranslationHandoff?
    coordinator.onFinish = { order.append("finish") }
    coordinator.onTranslate = {
      order.append("translate")
      handoff = $0
    }
    coordinator.begin()
    coordinator.attachSelection()
    #expect(coordinator.content?.translation == .available)

    coordinator.translateSelection()

    #expect(order == ["finish", "translate"])
    #expect(!coordinator.isOpen)
    #expect(presenter.events.last == .dismiss)
    #expect(handoff?.range == Self.selected)
    #expect(handoff?.text == "Thanks.")
    #expect(handoff?.isSameField() == true)
    #expect(sender.requests.isEmpty)
    // 前面の入力欄が替わったら、同じ入力欄と見なさない
    inspector.targets = [
      FocusedInsertionTarget(
        id: InsertionTargetID(rawValue: "other"), app: Self.app, secureField: .off)
    ]
    #expect(handoff?.isSameField() == false)
  }

  @Test("ASK-09: 読み直しに失敗したら、前に添えた入力欄と同じかを確かめられないため、翻訳へ渡さない。質問に添える文は残す")
  func translationDroppedWhenReattachFails() {
    let coordinator = coordinator()
    var handoffs = 0
    coordinator.onTranslate = { _ in handoffs += 1 }
    coordinator.begin()
    coordinator.attachSelection()
    #expect(coordinator.content?.translation == .available)

    field.selection = FieldSnapshot.Selection(location: 7, length: 0)
    coordinator.attachSelection()

    #expect(coordinator.content?.attachmentProblem == .noSelection)
    #expect(coordinator.content?.hasSelectionAttachment == true)
    #expect(coordinator.content?.translation == nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)
  }

  @Test("ASK-09: 質問を送る・外すと、選択テキストを添えていない扱いになり、翻訳へ渡さない")
  func translationHiddenAfterAskingOrRemoving() async {
    let coordinator = coordinator()
    var handoffs = 0
    coordinator.onTranslate = { _ in handoffs += 1 }
    coordinator.begin()
    coordinator.attachSelection()
    await asked(coordinator, "要約して")
    #expect(coordinator.content?.translation == nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)

    coordinator.attachSelection()
    #expect(coordinator.content?.translation == .available)
    coordinator.removeAttachment(.selection)
    #expect(coordinator.content?.translation == nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)
  }

  // MARK: 開く

  @Test("ASK-04: 前面がパスワード欄なら開かず、選択もクリップボードも読まず、通知だけ出して終える")
  func doesNotOpenOnSensitiveInput() {
    makeFrontSecure()
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }

    // ショートカットで開くとき（選択テキストを添える, ASK-11）も読まない
    #expect(coordinator.begin(attachingSelection: true) == .sensitiveInput)

    #expect(!coordinator.isOpen)
    #expect(presenter.panels.isEmpty)
    #expect(presenter.notices == [.sensitiveInput])
    #expect(finished == 1)
    #expect(clipboard.reads == 0)
    #expect(selectionField.selectedTextReads == 0)
  }

  @Test("ASK-04: 前面を判定できない（フォーカス中の要素が分からない）ときも開かない")
  func doesNotOpenWhenUndetermined() {
    inspector.targets = [nil]
    let coordinator = coordinator()

    #expect(coordinator.begin() == .sensitiveInput)
    #expect(!coordinator.isOpen)
  }

  @Test("ASK-01, ASK-03, CTX-03: 開くと前面のアプリの名前を出し、選択テキストを添えると指定しなければ選択テキストもクリップボードも読まない")
  func opensWithoutReading() {
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)

    let content = coordinator.content
    #expect(content?.appName == "Chat")
    #expect(content?.canInsert == true)
    #expect(content?.attachments.isEmpty == true)
    #expect(content?.historyEnabled == false)
    #expect(clipboard.reads == 0)
    #expect(selectionField.selectedTextReads == 0)
  }

  @Test("ASK-11: 選択テキストを添えて開く（ショートカット）と、選択テキストを添える。選択がなければ理由を出さない")
  func attachesSelectionWhenOpening() {
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)

    #expect(coordinator.content?.attachments == [AskAttachment(kind: .selection, text: "Thanks.")])
    #expect(coordinator.attachedSelection?.text == "Thanks.")
    coordinator.close()

    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(coordinator.content?.attachmentProblem == nil)
  }

  @Test("ASK-11: 値を読めない場所（Web ページなど）で選んだ文も、選択中のテキストだけを読んで添える。翻訳へは渡さない")
  func attachesSelectedTextWhenValueUnreadable() {
    field.readable = false
    let coordinator = coordinator()
    var handoffs = 0
    coordinator.onTranslate = { _ in handoffs += 1 }
    coordinator.begin(attachingSelection: true)

    #expect(coordinator.content?.attachments == [AskAttachment(kind: .selection, text: "Thanks.")])
    #expect(coordinator.content?.attachmentProblem == nil)
    #expect(coordinator.content?.showsQuickQuestions == true)
    #expect(coordinator.content?.translation == nil)
    coordinator.translateSelection()
    #expect(handoffs == 0)
  }

  @Test("ASK-11: 値を読めない場所で選択中のテキストも読めない・空白だけなら、理由を出さずに開く")
  func openingQuietlyWhenSelectedTextMissing() {
    field.readable = false
    selectionField.selectedTextOverride = "  "
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(coordinator.content?.attachmentProblem == nil)
    coordinator.close()

    selectionField.selectedTextReadable = false
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(coordinator.content?.attachmentProblem == nil)
  }

  @Test("ASK-04: 値を読めない場所でも、パスワード欄なら選択中のテキストを読まない")
  func selectedTextNotReadFromSecureField() {
    field.readable = false
    let coordinator = coordinator()
    coordinator.begin()
    makeFrontSecure()
    coordinator.attachSelection()

    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(selectionField.selectedTextReads == 0)
  }

  @Test("ASK-11: 選択テキストを読めない（入力欄を記録できない）ときも、理由を出さずに開く")
  func openingWithUnreadableSelectionIsQuiet() {
    inspector.recorded = nil
    let coordinator = coordinator()

    #expect(coordinator.begin(attachingSelection: true) == nil)
    #expect(coordinator.isOpen)
    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(coordinator.content?.attachmentProblem == nil)
  }

  @Test("ASK-05: 記録で入力欄の識別子が振り直されても、記録した後の前面と比べて挿入を出す")
  func insertAfterRecordAssignsNewID() {
    let renewed = InsertionTargetID(rawValue: "renewed")
    insertionTarget.recorded = renewed
    insertionTarget.onRecord = { [insertionTarget] in
      insertionTarget.targets = [
        FocusedInsertionTarget(id: renewed, app: Self.app, secureField: .off)
      ]
    }
    let coordinator = coordinator()
    coordinator.begin()

    #expect(coordinator.content?.canInsert == true)
  }

  @Test("ASK-05: 選択テキストを添えても、開いたときに記録した挿入先を記録し直さない")
  func attachingKeepsInsertionTarget() async {
    var insertionRecords = 0
    insertionTarget.onRecord = { insertionRecords += 1 }
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)
    coordinator.attachSelection()
    await asked(coordinator)

    await coordinator.insertAnswer(at: 0)

    #expect(insertionRecords == 1)
    #expect(inserter.inserted.first?.target == Self.target)
  }

  @Test("ASK-05: 開いたときの入力欄がなければ、挿入を出さない")
  func noInsertWithoutTarget() async {
    insertionTarget.recorded = nil
    let coordinator = coordinator()
    await asked(coordinator)

    #expect(coordinator.content?.canInsert == false)
    #expect(await coordinator.insertAnswer(at: 0) == nil)
    #expect(inserter.inserted.isEmpty)
  }

  // MARK: よく使う質問（ASK-12）

  @Test("ASK-12: よく使う質問は「分かりやすく説明して」「要約して」「言い換えて」「返事を考えて」の順で、文言をそのまま送る")
  func quickQuestionOrder() {
    #expect(
      AskQuickQuestion.allCases.map(\.question) == ["分かりやすく説明して", "要約して", "言い換えて", "返事を考えて"])
  }

  @Test("ASK-12: 添えた文がなければ、よく使う質問のボタンを出さず、押しても送らない")
  func quickQuestionsHiddenWithoutAttachment() {
    let coordinator = coordinator()
    coordinator.begin()

    #expect(coordinator.content?.showsQuickQuestions == false)
    #expect(!coordinator.ask(AskQuickQuestion.summarize))
    #expect(coordinator.content?.turns.isEmpty == true)
    #expect(sender.requests.isEmpty)
  }

  @Test("ASK-11, ASK-12: ショートカットで開いて選択テキストが添わると、よく使う質問を押せば決まった質問と選択テキストで送る")
  func quickQuestionSendsWithSelection() async {
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.content?.showsQuickQuestions == true)
    #expect(coordinator.content?.translation == .available)

    #expect(coordinator.ask(AskQuickQuestion.explain))
    await coordinator.waitForAnswer()

    #expect(sender.requests.count == 1)
    #expect(sender.requests.first?.question == "分かりやすく説明して")
    #expect(
      sender.requests.first?.attachments == [AskAttachment(kind: .selection, text: "Thanks.")])
    #expect(coordinator.content?.turns.last?.phase == .finished)
    // 送った文は画面から外れ、ボタンも消える
    #expect(coordinator.content?.attachments.isEmpty == true)
    #expect(coordinator.content?.showsQuickQuestions == false)
  }

  @Test("ASK-12: クリップボードを添えていてもボタンを出し、翻訳へ渡すボタンは出さない")
  func quickQuestionWithClipboard() async {
    clipboard.text = "コピーした文"
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.attachClipboard()

    #expect(coordinator.content?.showsQuickQuestions == true)
    #expect(coordinator.content?.translation == nil)
    #expect(coordinator.ask(AskQuickQuestion.reply))
    await coordinator.waitForAnswer()
    #expect(sender.requests.first?.question == "返事を考えて")
    #expect(sender.requests.first?.attachments == [AskAttachment(kind: .clipboard, text: "コピーした文")])
  }

  @Test("ASK-12: 送っている途中は、よく使う質問を押しても送らない")
  func quickQuestionWhileAnswering() async {
    sender.keepsOpen = true
    sender.events = { _ in [.partial("途")] }
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.ask(AskQuickQuestion.summarize))
    while sender.openStream == nil { await Task.yield() }
    coordinator.attachClipboard()  // 送っている途中は添えられない
    #expect(coordinator.content?.isAnswering == true)

    #expect(!coordinator.ask(AskQuickQuestion.rephrase))
    #expect(sender.requests.count == 1)
    sender.openStream?.finish()
    await coordinator.waitForAnswer()
  }

  @Test("ASK-12, ASK-04, AC-06: よく使う質問も ask と同じ判定を通り、前面が機密入力・同意がなければ送らない")
  func quickQuestionGoesThroughChecks() async {
    let coordinator = coordinator()
    coordinator.begin(attachingSelection: true)
    makeFrontSecure()
    #expect(coordinator.ask(AskQuickQuestion.summarize))
    await coordinator.waitForAnswer()
    #expect(sender.requests.isEmpty)
    #expect(coordinator.content?.turns.last?.phase == .failed(.sensitiveInput))
    coordinator.close()

    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .off)
    ]
    sender.unavailable = .consentNotGranted
    coordinator.begin(attachingSelection: true)
    #expect(coordinator.ask(AskQuickQuestion.summarize))
    await coordinator.waitForAnswer()
    #expect(sender.requests.isEmpty)
    #expect(coordinator.content?.turns.last?.phase == .failed(.consentNotGranted))
  }

  // MARK: 添える

  @Test("ASK-03: 選んだときだけ選択テキスト・クリップボードを読んで添え、外せる")
  func attachesWhenChosen() async {
    clipboard.text = "コピーした文"
    let coordinator = coordinator()
    coordinator.begin()

    coordinator.attachSelection()
    coordinator.attachClipboard()
    #expect(
      coordinator.content?.attachments == [
        AskAttachment(kind: .selection, text: "Thanks."),
        AskAttachment(kind: .clipboard, text: "コピーした文"),
      ])
    coordinator.removeAttachment(.clipboard)
    #expect(coordinator.content?.attachments == [AskAttachment(kind: .selection, text: "Thanks.")])

    await asked(coordinator)
    #expect(sender.requests.last?.attachments == [AskAttachment(kind: .selection, text: "Thanks.")])
    // 送った後は、次の質問に添える文を残さない
    #expect(coordinator.content?.attachments.isEmpty == true)
  }

  @Test("ASK-03: 選択がない・クリップボードが空なら理由を出す")
  func attachmentProblems() {
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    let coordinator = coordinator()
    coordinator.begin()

    coordinator.attachSelection()
    #expect(coordinator.content?.attachmentProblem == .noSelection)
    coordinator.attachClipboard()
    #expect(coordinator.content?.attachmentProblem == .clipboardEmpty)
    #expect(coordinator.content?.attachments.isEmpty == true)
  }

  @Test("ASK-07: 添える文が合わせて上限を超えるなら添えずに理由を出す")
  func attachmentTooLong() {
    clipboard.text = String(repeating: "あ", count: AskLimits.maxAttachmentCharacters)
    let coordinator = coordinator()
    coordinator.begin()

    coordinator.attachClipboard()
    coordinator.attachSelection()

    #expect(coordinator.content?.attachmentProblem == .tooLong)
    #expect(coordinator.content?.attachments.map(\.kind) == [.clipboard])
  }

  @Test("ASK-04: 開いた後に前面がパスワード欄になったら、選択テキストもクリップボードも読まない")
  func doesNotReadAfterFrontBecomesSensitive() {
    clipboard.text = "コピーした文"
    let coordinator = coordinator()
    coordinator.begin()
    makeFrontSecure()

    coordinator.attachClipboard()
    #expect(coordinator.content?.attachmentProblem == .sensitiveInput)
    coordinator.attachSelection()
    #expect(coordinator.content?.attachmentProblem == .sensitiveInput)

    #expect(clipboard.reads == 0)
    #expect(selectionField.selectedTextReads == 0)
    #expect(coordinator.content?.attachments.isEmpty == true)
  }

  // MARK: 送る

  @Test("ASK-05, CTX-03: 質問を1回だけ送り、回答を届いた順に出す。送るのは質問とスタイル区分だけでアプリの名前は送らない")
  func asksAndStreams() async {
    sender.events = { _ in Self.answer("回答です") }
    let coordinator = coordinator()
    await asked(coordinator)

    #expect(sender.requests.count == 1)
    let request = sender.requests.first
    #expect(request?.question == "説明して")
    #expect(request?.style == .concise)
    #expect(request?.history.isEmpty == true)
    #expect(sender.styleQueries == [Self.app])
    #expect(!String(describing: request as Any).contains("Chat"))
    let answers = presenter.panels.compactMap { $0.turns.last?.answer }
    #expect(answers.contains("回"))
    #expect(coordinator.content?.turns.last?.answer == "回答です")
    #expect(coordinator.content?.turns.last?.phase == .finished)
  }

  @Test("CTX-03: スタイル区分を添えない設定なら、スタイル区分を送らない")
  func withoutStyle() async {
    sender.storedPreferences.usesAppStyle = false
    let coordinator = coordinator()
    await asked(coordinator)

    #expect(sender.requests.first?.style == nil)
  }

  @Test("ASK-04: 開いた後に前面がパスワード欄になったら、打った質問も送らず、すでに添えたものも送らない")
  func doesNotSendAfterFrontBecomesSensitive() async {
    history.isEnabled = true
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.attachSelection()
    makeFrontSecure()

    await asked(coordinator)

    #expect(sender.requests.isEmpty)
    #expect(sender.styleQueries.isEmpty)
    #expect(coordinator.content?.turns.last?.phase == .failed(.sensitiveInput))
    await coordinator.waitForHistory()
    #expect(history.records.isEmpty)
  }

  @Test("ASK-06: 続けて質問すると、この会話のやり取りを添える。送れなかったやり取りは添えない")
  func followUpIncludesExchanges() async {
    sender.events = { request in Self.answer("回答\(request.history.count + 1)") }
    let coordinator = coordinator()
    await asked(coordinator, "1つ目")
    sender.unavailable = .budgetUnavailable
    await asked(coordinator, "送れない")
    sender.unavailable = nil
    await asked(coordinator, "2つ目")

    let last = sender.requests.last
    #expect(last?.question == "2つ目")
    #expect(last?.history == [AskExchange(question: "1つ目", answer: "回答1")])
  }

  @Test("ASK-06: 閉じると会話は終わり、次に開いたときは前のやり取りを送らない")
  func closingEndsConversation() async {
    let coordinator = coordinator()
    await asked(coordinator, "1つ目")
    coordinator.close()
    await asked(coordinator, "新しい会話")

    #expect(sender.requests.last?.history.isEmpty == true)
    #expect(coordinator.content?.turns.count == 1)
  }

  @Test("AI-04: 失敗しても自動で送り直さず、「もう一度」で同じ質問を1回だけ送り直す")
  func retryOnlyByUser() async {
    sender.events = { _ in [.failed(.stream(.provider(.timeout)))] }
    let coordinator = coordinator()
    await asked(coordinator)

    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.turns.last?.phase == .failed(.failed))

    sender.events = { _ in Self.answer("回答") }
    coordinator.retry()
    await coordinator.waitForAnswer()
    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.question == "説明して")
    #expect(coordinator.content?.turns.count == 1)
    #expect(coordinator.content?.turns.last?.phase == .finished)
  }

  @Test("ASK-05: 送れない理由（同意なし・API キーなし・予算）を出し、設定を開ける理由には行き先がある")
  func showsProblems() async {
    for problem: AskProblem in [.consentNotGranted, .apiKeyNotSet, .budgetExceeded] {
      sender.unavailable = problem
      let coordinator = coordinator()
      await asked(coordinator)
      #expect(coordinator.content?.turns.last?.phase == .failed(problem))
      #expect(problem.settingsDestination != nil)
      coordinator.close()
    }
  }

  @Test("ASK-07: 10往復に達したら、続けて質問できない")
  func turnLimit() async {
    let coordinator = coordinator()
    for index in 0..<AskLimits.maxTurns {
      await asked(coordinator, "質問\(index)")
    }

    #expect(coordinator.content?.canAsk == false)
    #expect(!coordinator.ask("もう1つ"))
    #expect(sender.requests.count == AskLimits.maxTurns)
  }

  @Test("ASK-05: 止めると届いた分を残し、続けて質問するとその分をやり取りとして添える")
  func stopKeepsDelivered() async throws {
    sender.keepsOpen = true
    sender.events = { _ in [.partial("途中まで")] }
    history.isEnabled = true
    let coordinator = coordinator()
    coordinator.begin()
    #expect(coordinator.ask("1つ目"))
    try await waitUntil { coordinator.content?.turns.last?.answer == "途中まで" }

    coordinator.escape()

    #expect(coordinator.isOpen)
    #expect(coordinator.content?.turns.last?.phase == .stopped)
    #expect(coordinator.content?.turns.last?.answer == "途中まで")
    await coordinator.waitForHistory()
    #expect(history.records.last?.conversation.turns.map(\.answer) == ["途中まで"])

    sender.keepsOpen = false
    sender.events = { _ in Self.answer("回答") }
    await asked(coordinator, "2つ目")
    #expect(sender.requests.last?.history == [AskExchange(question: "1つ目", answer: "途中まで")])
  }

  @Test("ASK-05: Esc は回答が届いていなければパネルを閉じる")
  func escapeCloses() async {
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }
    await asked(coordinator)

    coordinator.escape()
    #expect(!coordinator.isOpen)
    #expect(presenter.dismissed)
    #expect(finished == 1)
  }

  // MARK: コピー・挿入

  @Test("ASK-05: 回答をコピーできる。届き終わっていない・送れなかった回答はコピーしない")
  func copiesAnswer() async {
    sender.events = { _ in Self.answer("回答です") }
    let coordinator = coordinator()
    await asked(coordinator)

    #expect(coordinator.copyAnswer(at: 0))
    #expect(presenter.events.last == .copy("回答です"))
    #expect(!coordinator.copyAnswer(at: 1))
  }

  @Test("ASK-05, INS-05: 挿入はパネルを閉じてから、開いたときの入力欄を記録した挿入部品で1回だけ入れる")
  func insertsAfterClosing() async {
    sender.events = { _ in Self.answer("回答です") }
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }
    await asked(coordinator)
    var closedBeforeInsert = false
    inserter.onInsert = { closedBeforeInsert = !coordinator.isOpen && presenter.dismissed }

    let report = await coordinator.insertAnswer(at: 0)

    #expect(report != nil)
    #expect(closedBeforeInsert)
    #expect(inserter.inserted.map(\.text) == ["回答です"])
    #expect(inserter.inserted.first?.target == Self.target)
    #expect(presenter.notices == [.inserted(verified: true)])
    #expect(finished == 1)
  }

  @Test("INS-05: 成功不明でも再試行せず、確かめられていないことを知らせる")
  func insertUnconfirmed() async {
    inserter.result = .unconfirmed(.pasteboard)
    let coordinator = coordinator()
    await asked(coordinator)

    await coordinator.insertAnswer(at: 0)

    #expect(inserter.inserted.count == 1)
    #expect(presenter.notices == [.inserted(verified: false)])
  }

  // MARK: 履歴

  @Test("ASK-08: 履歴がオフなら履歴を探せない")
  func historyDisabled() async {
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()

    #expect(coordinator.content?.history == nil)
    #expect(history.queries.isEmpty)
  }

  @Test("ASK-08: 履歴がオンなら、回答が届き終わるたびに同じ会話を保存し直す。開いたときの前面の判定を渡す")
  func recordsConversation() async {
    history.isEnabled = true
    sender.events = { request in Self.answer("回答\(request.history.count + 1)") }
    let coordinator = coordinator()
    await asked(coordinator, "1つ目")
    await asked(coordinator, "2つ目")
    await coordinator.waitForHistory()

    #expect(history.records.count == 2)
    #expect(history.records[0].conversation.id == history.records[1].conversation.id)
    #expect(history.records.last?.conversation.turns.map(\.question) == ["1つ目", "2つ目"])
    #expect(history.records.last?.decision.allowsHistory == true)
  }

  @Test("ASK-08: 履歴の一覧を出した後に設定画面から全部消したら、一覧に残った会話を開き直さず探し直す")
  func doesNotReopenAfterRemovingAll() async throws {
    history.isEnabled = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.history?.results.map(\.id) == [saved.id])

    try history.removeAll()
    coordinator.reopen(saved.id)
    await coordinator.waitForHistory()

    #expect(coordinator.content?.turns.isEmpty == true)
    #expect(coordinator.content?.history?.results.isEmpty == true)
    #expect(history.queries == ["", ""])
  }

  @Test("ASK-08: 設定画面から全部消したと知らされたら、出している一覧をすぐ消して探し直す")
  func clearsListWhenRemovedAll() async throws {
    history.isEnabled = true
    history.stored = [
      AskConversation(
        startedAt: Date(timeIntervalSince1970: 0),
        turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    ]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.history?.results.count == 1)

    try history.removeAll()
    coordinator.historyRemovedAll()
    #expect(coordinator.content?.history?.results.isEmpty == true)
    await coordinator.waitForHistory()
    #expect(coordinator.content?.history?.results.isEmpty == true)
    #expect(history.queries == ["", ""])

    // 履歴をオフにしてから消したときは、履歴の表示を閉じる
    history.isEnabled = false
    coordinator.historyRemovedAll()
    #expect(coordinator.content?.history == nil)
  }

  @Test("ASK-08: 探している間に設定画面から全部消したら、消す前の結果を出さずに探し直す")
  func discardsSearchStartedBeforeRemovingAll() async throws {
    history.isEnabled = true
    history.stored = [
      AskConversation(
        startedAt: Date(timeIntervalSince1970: 0),
        turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    ]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.history?.results.count == 1)
    // 一覧を出した後に探し直し、結果が返る前に全部消す
    history.holdsSearches = true
    coordinator.searchHistory("前")
    while history.heldSearchCount == 0 { await Task.yield() }
    try history.removeAll()
    // 消す前の結果を返させ、探し直しは待たせたまま、出している一覧が消えたかを確かめる
    history.resumeHeldSearches()
    while history.queries.count < 3 || history.heldSearchCount == 0 { await Task.yield() }
    #expect(coordinator.content?.history?.results.isEmpty == true)

    history.releaseSearches()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.history?.results.isEmpty == true)
    #expect(history.queries == ["", "前", "前"])
  }

  @Test("ASK-06, ASK-08: 履歴の会話を開き直して続けて質問すると、その会話のやり取りを添え、同じ会話として保存する")
  func reopensConversation() async {
    history.isEnabled = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    let coordinator = coordinator()
    coordinator.begin()

    coordinator.openHistory()
    await coordinator.waitForHistory()
    #expect(history.queries == [""])
    #expect(coordinator.content?.history?.results.map(\.id) == [saved.id])

    coordinator.reopen(saved.id)
    #expect(coordinator.content?.history == nil)
    await asked(coordinator, "続き")
    await coordinator.waitForHistory()

    #expect(sender.requests.last?.history == [AskExchange(question: "前の質問", answer: "前の回答")])
    #expect(history.records.last?.conversation.id == saved.id)
    #expect(history.records.last?.conversation.turns.count == 2)
  }

  @Test("ASK-08: 履歴を1件消せる。開いている会話を消したら、その後の保存で消した会話を作り直さない")
  func removesHistory() async {
    history.isEnabled = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    coordinator.reopen(saved.id)
    coordinator.openHistory()
    await coordinator.waitForHistory()

    await coordinator.removeHistory(saved.id)

    #expect(history.removed == [saved.id])
    #expect(coordinator.content?.history?.results.isEmpty == true)
    coordinator.closeHistory()
    await asked(coordinator, "続き")
    await coordinator.waitForHistory()
    #expect(history.records.last?.conversation.id != saved.id)
  }

  /// 履歴から開き直した会話に続けて質問し、その保存を待たせたまま履歴を開く。開き直した会話を返す
  private func reopenedWithHeldRecord(_ coordinator: AskCoordinator) async throws -> AskConversation
  {
    history.isEnabled = true
    history.savesToStored = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    coordinator.reopen(saved.id)
    history.holdsRecords = true
    #expect(coordinator.ask("続き1"))
    await coordinator.waitForAnswer()
    try await waitUntil { history.heldRecordCount == 1 }
    coordinator.openHistory()
    try await waitUntil { coordinator.content?.history?.results.map(\.id) == [saved.id] }
    return saved
  }

  @Test("ASK-08: 保存が終わる前に会話を消しても、後から保存して消した会話を戻さない")
  func removeWaitsForPendingRecord() async throws {
    let coordinator = coordinator()
    let saved = try await reopenedWithHeldRecord(coordinator)

    let removal = Task { await coordinator.removeHistory(saved.id) }
    // 消し始めたら、一覧から外れる
    try await waitUntil { coordinator.content?.history?.results.isEmpty == true }
    history.releaseRecords()
    await removal.value
    await coordinator.waitForHistory()

    #expect(history.removed == [saved.id])
    #expect(!history.stored.contains { $0.id == saved.id })
  }

  @Test("ASK-08: 削除を待つ間に同じ会話の保存が予約されても、消した会話を戻さない")
  func removeBeforeLaterRecord() async throws {
    let coordinator = coordinator()
    let saved = try await reopenedWithHeldRecord(coordinator)

    let removal = Task { await coordinator.removeHistory(saved.id) }
    try await waitUntil { coordinator.content?.history?.results.isEmpty == true }
    // 削除を待つ間に、履歴を閉じて続けて質問する
    coordinator.closeHistory()
    #expect(coordinator.ask("続き2"))
    await coordinator.waitForAnswer()
    history.releaseRecords()
    await removal.value
    await coordinator.waitForHistory()

    #expect(!history.stored.contains { $0.id == saved.id })
    #expect(history.records.last?.conversation.turns.map(\.question) == ["前の質問", "続き1", "続き2"])
  }

  @Test("ASK-08: 消している途中の会話は、一覧に出さず開き直さない")
  func pendingRemovalCannotReopen() async throws {
    let coordinator = coordinator()
    let saved = try await reopenedWithHeldRecord(coordinator)

    let removal = Task { await coordinator.removeHistory(saved.id) }
    try await waitUntil { coordinator.content?.history?.results.isEmpty == true }
    coordinator.searchHistory("")
    await Task.yield()
    coordinator.reopen(saved.id)

    #expect(coordinator.content?.history != nil)
    #expect(coordinator.content?.history?.results.contains { $0.id == saved.id } != true)
    history.releaseRecords()
    await removal.value
    await coordinator.waitForHistory()
    #expect(!history.stored.contains { $0.id == saved.id })
  }

  @Test("ASK-08: 履歴を開いた後に設定でオフにしたら、探す・開き直す・消すをせず、履歴の表示を閉じる")
  func historyDisabledAfterOpening() async {
    history.isEnabled = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()

    history.isEnabled = false
    coordinator.reopen(saved.id)
    #expect(coordinator.content?.turns.isEmpty == true)
    #expect(coordinator.content?.history == nil)
    #expect(coordinator.content?.historyEnabled == false)
    await coordinator.removeHistory(saved.id)
    coordinator.searchHistory("前")
    #expect(history.removed.isEmpty)
    #expect(history.queries == [""])
  }

  @Test("ASK-08: 履歴をオフにした後でオンに戻したら、パネルを閉じなくても履歴を開ける")
  func historyReenabled() async {
    history.isEnabled = true
    let coordinator = coordinator()
    coordinator.begin()
    history.isEnabled = false
    coordinator.openHistory()
    #expect(coordinator.content?.history == nil)
    #expect(coordinator.content?.historyEnabled == false)

    history.isEnabled = true
    coordinator.openHistory()
    #expect(coordinator.content?.history != nil)
    #expect(coordinator.content?.historyEnabled == true)
  }

  @Test("ASK-08: 探している間に履歴をオフにしたら、探した結果を出さずに履歴の表示を閉じる")
  func searchFinishesAfterDisabled() async throws {
    history.isEnabled = true
    history.stored = [
      AskConversation(
        startedAt: Date(timeIntervalSince1970: 0),
        turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    ]
    history.holdsSearches = true
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    try await waitUntil { history.heldSearchCount == 1 }

    history.isEnabled = false
    history.releaseSearches()
    await coordinator.waitForHistory()

    #expect(coordinator.content?.history == nil)
    #expect(coordinator.content?.historyEnabled == false)
  }

  @Test("ASK-08: 消す前に始めた検索が消し終えた後に返っても、消した会話を一覧に戻さない")
  func staleSearchAfterRemoval() async throws {
    history.isEnabled = true
    let saved = AskConversation(
      startedAt: Date(timeIntervalSince1970: 0),
      turns: [AskConversation.Turn(question: "前の質問", answer: "前の回答")])
    history.stored = [saved]
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()
    await coordinator.waitForHistory()
    // 消す前に探し始め、結果を返すのを待たせる（結果には消す会話が入っている）
    history.holdsSearches = true
    coordinator.searchHistory("前")
    try await waitUntil { history.heldSearchCount == 1 }

    await coordinator.removeHistory(saved.id)
    try await waitUntil { history.heldSearchCount == 2 }
    history.releaseSearches()
    await coordinator.waitForHistory()

    #expect(history.removed == [saved.id])
    #expect(coordinator.content?.history?.results.isEmpty == true)
    coordinator.reopen(saved.id)
    #expect(coordinator.content?.turns.isEmpty == true)
  }

  @Test("ASK-08: Esc は履歴を探している間は履歴だけを閉じる")
  func escapeClosesHistory() async {
    history.isEnabled = true
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.openHistory()

    coordinator.escape()

    #expect(coordinator.isOpen)
    #expect(coordinator.content?.history == nil)
  }

  // MARK: ログ

  @Test("ASK-10: パネルの内容の文字列表現に、質問・回答・添えた文を出さない")
  func descriptionHidesText() async {
    clipboard.text = "添えた秘密"
    sender.events = { _ in Self.answer("回答の秘密") }
    let coordinator = coordinator()
    coordinator.begin()
    coordinator.attachClipboard()
    await asked(coordinator, "質問の秘密")

    guard let content = coordinator.content, let turn = content.turns.last else {
      Issue.record("パネルが開いていない")
      return
    }
    let text =
      "\(String(describing: content))\(String(reflecting: content))"
      + "\(String(describing: turn))\(String(reflecting: turn))"
    #expect(!text.contains("秘密"))
  }

  /// 条件がそろうまで待つ（最大2秒）
  private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
  }
}

/// 翻訳へ渡せるかを、テストの途中で替える（ASK-09, #447）
@MainActor
private final class TranslationAvailabilityBox {
  var value = AskTranslationAvailability.disabled
}
