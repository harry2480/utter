import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳ウィンドウの流れ（TRN-12〜14）。空のウィンドウ・打った文・履歴の保存と開き直し・今月の推定費用。
/// AX・ウィンドウ・クラウド AI・データベースは Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationWindowFlowTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"
  private static let value = "Hello. Thanks."

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationWindowFlowTests.value,
    selection: FieldSnapshot.Selection(location: 7, length: 7))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationWindowFlowTests.target, app: TranslationWindowFlowTests.app,
        secureField: .off)
    ],
    recorded: TranslationWindowFlowTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let history = StubTranslationHistory()
  let usage = StubTranslationUsage()
  let gate = StubEditModeSessionGate()

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
  private static let polite = TranslationCandidate(tone: .polite, text: "ありがとうございます。")

  init() {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [Self.natural, Self.polite], note: "解説", backTranslation: nil,
            usage: nil))
      ]
    }
  }

  private func coordinator() -> TranslationCoordinator {
    TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history, usage: usage,
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  private func entry(source: String = "See you tomorrow.") -> TranslationHistoryEntry {
    TranslationHistoryEntry(
      createdAt: Date(timeIntervalSince1970: 1_700_000_000), source: source,
      sourceLanguage: "en", target: "ja",
      candidates: [
        .init(tone: "natural", text: "また明日。"), .init(tone: "polite", text: "また明日お会いしましょう。"),
      ],
      note: "別れのあいさつ")
  }

  // MARK: 空のウィンドウ（TRN-14）

  @Test("TRN-14: 空のウィンドウを開くと、選択を読まず・送らずに空の状態と履歴の一覧・今月の推定費用を出す")
  func openWindowShowsEmptyState() async {
    history.seed(entry())
    usage.text = "¥120"
    let coordinator = coordinator()

    coordinator.openWindow()
    await coordinator.waitForHistory()

    #expect(coordinator.isOpen)
    #expect(coordinator.content == nil)
    #expect(presenter.emptyCount == 1)
    #expect(presenter.panels.isEmpty)
    #expect(sender.requests.isEmpty)
    #expect(presenter.lastHistory?.items.map(\.title) == ["See you tomorrow."])
    #expect(presenter.lastHistory?.isEnabled == true)
    #expect(presenter.events.contains(.usage("¥120")))
  }

  @Test("TRN-14: 本体ウィンドウの入口から開くと、録音・ほかのパネルと調停する。開いていれば前に出すだけ")
  func controllerOpensWindowThroughArbiter() async {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = TranslationController(
      coordinator: coordinator(), arbiter: arbiter, presenter: presenter)

    controller.openWindow()

    #expect(controller.isOpen)
    #expect(arbiter.active == .translation)
    #expect(presenter.emptyCount == 1)

    presenter.panelLowered = true
    controller.openWindow()

    #expect(presenter.emptyCount == 1)
    #expect(presenter.events.last == .bringToFront)

    controller.coordinator.close()

    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
  }

  @Test("TRN-14: 録音中・ほかのパネルを開いている間は、入口から開かず通知だけ出す")
  func controllerOpenWindowBusy() {
    gate.isIdle = false
    let busy = TranslationController(
      coordinator: coordinator(), arbiter: PanelFeatureArbiter(gate: gate), presenter: presenter)

    busy.openWindow()

    #expect(!busy.isOpen)
    #expect(presenter.notices == [.sessionInProgress])

    gate.isIdle = true
    let arbiter = PanelFeatureArbiter(gate: gate)
    #expect(arbiter.begin(.ask) == nil)
    let other = TranslationController(
      coordinator: coordinator(), arbiter: arbiter, presenter: presenter)

    other.openWindow()

    #expect(!other.isOpen)
    #expect(presenter.notices == [.sessionInProgress, .otherPanelOpen])
    #expect(presenter.emptyCount == 0)
  }

  @Test("TRN-14: 本体ウィンドウの「翻訳」では、調停して空の状態で中に出し、離れたら閉じて調停を終える")
  func controllerShowsInMainWindow() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = TranslationController(
      coordinator: coordinator(), arbiter: arbiter, presenter: presenter)

    let shown = controller.showInMainWindow(leave: {})
    #expect(shown)
    #expect(presenter.isInMainWindow)
    #expect(controller.coordinator.isOpen)
    #expect(arbiter.active == .translation)
    #expect(presenter.emptyCount == 1)

    controller.leaveMainWindow()
    #expect(!presenter.isInMainWindow)
    #expect(!controller.coordinator.isOpen)
    #expect(presenter.dismissed)
    #expect(arbiter.active == nil)
  }

  @Test("TRN-14: 翻訳ウィンドウで開いていれば、空にせずそのまま本体ウィンドウへ移す")
  func controllerMovesOpenWindowIntoMainWindow() {
    let controller = TranslationController(
      coordinator: coordinator(), arbiter: PanelFeatureArbiter(gate: gate), presenter: presenter)
    controller.openWindow()
    #expect(presenter.emptyCount == 1)

    let shown = controller.showInMainWindow(leave: {})
    #expect(shown)
    #expect(presenter.emptyCount == 1)
    #expect(!presenter.dismissed)
  }

  @Test("TRN-14: 録音中は本体ウィンドウの「翻訳」でも開かず、通知して本体ウィンドウに出すのをやめる")
  func controllerShowInMainWindowBusy() {
    gate.isIdle = false
    let controller = TranslationController(
      coordinator: coordinator(), arbiter: PanelFeatureArbiter(gate: gate), presenter: presenter)

    let shown = controller.showInMainWindow(leave: {})
    #expect(!shown)
    #expect(!presenter.isInMainWindow)
    #expect(presenter.notices == [.sessionInProgress])

    // 離れても、開いていないので何も閉じない
    controller.leaveMainWindow()
    #expect(!presenter.dismissed)
  }

  @Test("TRN-14: 打った文を訳している途中に中断したら、そのあと届いても履歴に残さない")
  func cancelledTypedTranslationIsNotRecorded() async {
    sender.keepsOpen = true
    // 届くのは中断の後に流す分だけにする
    sender.events = { _ in [] }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped("Thank you."))
    // 送信はほかのテストと並んで走るため、ストリームが開くまで十分に待ち、開いたことを確かめてから中断する
    for _ in 0..<10_000 where sender.openStream == nil { await Task.yield() }
    #expect(sender.openStream != nil)
    #expect(coordinator.content?.canCancelTranslation == true)

    coordinator.cancelTranslation()
    sender.openStream?.yield(
      .finished(
        TranslationResult(
          candidates: [TranslationCandidate(tone: .natural, text: "ありがとう。")],
          note: nil, backTranslation: nil, usage: nil)))
    sender.openStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(coordinator.content?.phase == .problem(.cancelled))
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-14: 会話を話し手ごとに訳し、書いた返信を会話を参考に相手の言語へ訳す。文体は返信にだけ添え、履歴には残さない")
  func translatesConversationAndReply() async {
    sender.events = { request in
      let text =
        if case .conversationReply = request.kind { "How about Friday?" } else {
          "**Alice**\n金曜に会えますか？"
        }
      return [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: text)],
            note: request.kind == .conversation ? "会う日を決めたい" : nil, backTranslation: nil,
            usage: nil))
      ]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(!coordinator.translateConversation("https://example.com/a"))
    let polite = TranslationAppliedWritingStyle(name: "丁寧", instruction: "丁寧に")
    // 返信を書けるのは会話の訳が届いてから
    #expect(!coordinator.replyToConversation("金曜は？"))
    #expect(
      coordinator.translateConversation("Alice: Can we meet on Friday?", writingStyle: polite))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    let first = sender.requests.last
    #expect(first?.kind == .conversation)
    #expect(first?.targetLanguage == .japanese)
    #expect(first?.writingStyle == nil)
    #expect(coordinator.content?.isConversation == true)
    #expect(coordinator.content?.note == "会う日を決めたい")
    #expect(coordinator.content?.canRephrase == false)
    #expect(coordinator.content?.canReplyToConversation == true)
    #expect(history.stored.isEmpty)

    #expect(coordinator.replyToConversation("  金曜はどうですか  "))
    await coordinator.waitForTranslation()
    let reply = sender.requests.last
    #expect(reply?.kind == .conversationReply(conversation: "Alice: Can we meet on Friday?"))
    #expect(reply?.source == "金曜はどうですか")
    #expect(reply?.targetLanguage == .english)
    #expect(reply?.writingStyle == "丁寧に")
    #expect(coordinator.content?.conversationReply?.text == "How about Friday?")
    #expect(coordinator.content?.conversationReply?.isFinished == true)
    #expect(coordinator.copyConversationReply())
    #expect(presenter.events.last == .copy("How about Friday?"))
    // 会話の訳は残す
    #expect(coordinator.content?.applicableCandidate?.text == "**Alice**\n金曜に会えますか？")
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-14: 返信を訳せなければ、会話の訳を残して返信の欄に理由を出す")
  func conversationReplyFailure() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateConversation("Alice: Hi"))
    await coordinator.waitForTranslation()
    sender.unavailable = .failed
    #expect(coordinator.replyToConversation("こんにちは"))
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.conversationReply?.problem == .failed)
    #expect(coordinator.content?.phase == .finished)
    #expect(coordinator.content?.canReplyToConversation == true)
  }

  @Test("TRN-14: 返信を訳している途中は Esc ×2 で返信だけを止め、会話の訳は残す")
  func cancelsConversationReply() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateConversation("Alice: Hi"))
    await coordinator.waitForTranslation()
    sender.events = { _ in [] }
    sender.keepsOpen = true
    #expect(coordinator.replyToConversation("こんにちは"))
    for _ in 0..<10_000 where sender.openStream == nil { await Task.yield() }
    #expect(sender.openStream != nil)
    #expect(coordinator.content?.canCancelTranslation == true)

    coordinator.cancelTranslation()
    #expect(coordinator.content?.conversationReply?.problem == .cancelled)
    #expect(coordinator.content?.phase == .finished)
    #expect(coordinator.content?.canReplyToConversation == true)
    sender.openStream?.finish()
  }

  @Test("TRN-14: 会話の訳を中断したあとに打つ文は、会話として送らない")
  func cancelledConversationDoesNotResendAsConversation() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    sender.events = { _ in [] }
    sender.keepsOpen = true
    #expect(coordinator.translateConversation("Alice: Hi"))
    for _ in 0..<10_000 where sender.openStream == nil { await Task.yield() }
    coordinator.cancelTranslation()
    #expect(coordinator.content?.isConversation == true)
    #expect(coordinator.content?.resendsTypedAsConversation == false)
    sender.openStream?.finish()
  }

  @Test("TRN-14: 長すぎて断られた会話は、直して送り直しても会話として訳す")
  func resendsRefusedConversation() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    let long = String(repeating: "a", count: TranslationLimits.maxSourceCharacters + 1)
    _ = coordinator.translateConversation(long)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.resendsTypedAsConversation == true)
    // 普通の翻訳の失敗は会話として送り直さない
    _ = coordinator.translateTyped(long)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.resendsTypedAsConversation == false)
  }

  @Test("TRN-14: 「文体を調整」で選んだ文体を、訳す・言い直すときの指示として添える。添削・日本語以外の訳す先の関西弁では添えない")
  func typedTranslationWithWritingStyle() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(presenter.writingStyles.last == TranslationWritingStyleSettings())

    let polite = TranslationAppliedWritingStyle(name: "丁寧", instruction: "丁寧に書いて")
    #expect(coordinator.translateTyped("Thank you.", writingStyle: polite))
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == "丁寧に書いて")
    #expect(coordinator.content?.writingStyle == polite)

    // 訳す先を変えて訳し直しても同じ文体を使う
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == "丁寧に書いて")

    // 原文のカードで直して訳し直しても同じ文体を使う
    #expect(coordinator.translateEditedSource("Thank you so much."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == "丁寧に書いて")

    // 日本語のときだけ使う文体は、訳す先が日本語でなければ添えない（原文が英語なら訳す先は日本語）
    sender.storedPreferences.lastTarget = nil
    let kansai = TranslationAppliedWritingStyle(
      name: "関西弁", instruction: "関西弁で", japaneseOnly: true)
    #expect(coordinator.translateTyped("Thank you.", writingStyle: kansai))
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == "関西弁で")
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == nil)
    // 日本語へ訳し直せば、選んでいた文体をまた使う
    coordinator.chooseTarget(.japanese)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == "関西弁で")

    #expect(coordinator.proofreadTyped("I has a pen."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.writingStyle == nil)
    #expect(coordinator.content?.writingStyle == nil)
  }

  @Test("TRN-14: 文体の状態を保存し、入力画面に映す。送らない")
  func savesWritingStyles() {
    let coordinator = coordinator()
    coordinator.openWindow()
    var settings = TranslationWritingStyleSettings(isEnabled: true, selectedID: "builtin.polite")
    settings.setHidden(true, id: "builtin.casual")
    coordinator.setWritingStyles(settings)
    #expect(sender.storedPreferences.writingStyles == settings)
    #expect(presenter.writingStyles.last == settings)
    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-14: 「添削する」は打った文を同じ言語のまま添削として送り、結果を出す。翻訳の履歴には残さない")
  func proofreadsTypedText() async {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "I have a pen.")],
            note: "「has」を「have」にした。", backTranslation: nil, usage: nil))
      ]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.proofreadTyped("I has a pen.", situation: "仕事のメールで"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    let request = sender.requests.first
    #expect(request?.kind == .proofread)
    #expect(request?.targetLanguage == .english)
    #expect(request?.situation == "仕事のメールで")
    let content = coordinator.content
    #expect(content?.isProofread == true)
    #expect(content?.phase == .finished)
    #expect(content?.applicableCandidate?.text == "I have a pen.")
    #expect(content?.note == "「has」を「have」にした。")
    // 言い直し・続きの質問・わかりやすくは出さない
    #expect(content?.canRephrase == false)
    #expect(content?.canAskFollowUp == false)
    #expect(content?.canShowPlain == false)
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-14: 添削の結果から訳す先を選ぶと、同じ原文を訳す。リンクは添削しない")
  func proofreadThenTranslate() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(!coordinator.proofreadTyped("https://example.com/a"))
    #expect(sender.requests.isEmpty)

    #expect(coordinator.proofreadTyped("I has a pen."))
    await coordinator.waitForTranslation()
    coordinator.chooseTarget(.japanese)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.kind == .translate)
    #expect(sender.requests.last?.targetLanguage == .japanese)
    #expect(coordinator.content?.isProofread == false)
  }

  @Test("TRN-14: 入力画面の「@」で選んだ文脈を添えて訳し、直近の状況に残す。上限を超えれば送らない")
  func typedTranslationWithSituation() async {
    let coordinator = coordinator()
    coordinator.openWindow()

    let tooLong = String(repeating: "あ", count: TranslationLimits.maxSituationCharacters + 1)
    #expect(!coordinator.translateTyped("Thank you.", situation: tooLong))
    #expect(sender.requests.isEmpty)

    #expect(coordinator.translateTyped("Thank you.", situation: "  仕事のメールで "))
    await coordinator.waitForTranslation()
    #expect(sender.requests.first?.situation == "仕事のメールで")
    #expect(coordinator.content?.situation == "仕事のメールで")
    #expect(sender.storedPreferences.recentSituations.first == "仕事のメールで")
  }

  @Test("TRN-14・19: リンクを訳すときは「@」の文脈を使わない")
  func pageTranslationIgnoresSituation() async {
    sender.storedPreferences.pageReadingConfirmed = true
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped("https://example.com/a", situation: "仕事のメールで"))
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.situation == nil)
    #expect(sender.storedPreferences.recentSituations.isEmpty)
  }

  // MARK: 打った文（TRN-13）

  @Test("TRN-13: 下の入力欄に打った文は前後の空白を除いて訳し、置き換えずにコピーだけ使える")
  func typedTextIsCopyOnly() async {
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped("  Good morning.\n"))
    await coordinator.waitForTranslation()

    #expect(sender.requests.map(\.source) == ["Good morning."])
    #expect(coordinator.content?.canReplace == false)
    #expect(coordinator.content?.sourceKind == .typed)
    #expect(coordinator.content?.phase == .finished)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(field.value == Self.value)
    #expect(coordinator.copySelected())
    #expect(presenter.events.contains(.copy("ありがとう。")))
  }

  @Test("TRN-14: 訳し終えたら、費用の記録の後に今月の推定費用を読み直す")
  func reloadsUsageAfterTranslation() async {
    usage.text = "¥120"
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    #expect(usage.reads == 1)

    usage.text = "¥135"
    #expect(coordinator.translateTyped("Good morning."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(usage.reads == 2)
    #expect(
      presenter.events.last(where: { if case .usage = $0 { true } else { false } })
        == .usage("¥135"))
  }

  @Test("TRN-13: 空のウィンドウで選んだ訳す先へ訳す。原文がその言語でも、ほかの言語に変えない")
  func typedTextUsesChosenEmptyTarget() async {
    let coordinator = coordinator()
    coordinator.openWindow()

    // 原文は英語と判定される。訳す先に英語を選んだら、日本語に変えずに英語のまま送る
    coordinator.chooseTarget(.english)
    #expect(coordinator.translateTyped("Good morning."))
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.target == .english)
    #expect(sender.requests.isEmpty)
    #expect(coordinator.content?.phase == .alreadyInTarget)

    // 選んだ訳す先は1回の翻訳で使い終える。次は原文の言語から決める
    coordinator.startNew()
    #expect(coordinator.translateTyped("Good night."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.targetLanguage == .japanese)
  }

  @Test("TRN-13: 空白だけ・ウィンドウを開いていないときは訳さない")
  func typedTextIgnoresBlank() {
    let coordinator = coordinator()

    #expect(!coordinator.translateTyped("Hello"))
    coordinator.openWindow()
    #expect(!coordinator.translateTyped(" \n "))

    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-13 / AC-06: 前面がパスワード欄なら、打った文も送らず、履歴にも残さない")
  func typedTextInSensitiveFrontIsNotSent() async {
    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)]
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped("Secret plan"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(sender.requests.isEmpty)
    #expect(coordinator.content?.phase == .problem(.sensitiveInput))
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-11: 原文をコピーできる")
  func copySource() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(!coordinator.copySource())

    coordinator.translateTyped("Good night.")

    #expect(coordinator.copySource())
    #expect(presenter.events.contains(.copy("Good night.")))
  }

  // MARK: 履歴（TRN-12）

  @Test("TRN-12: 訳し終えた翻訳を履歴に残し、一覧に出す（選んだ文の翻訳・打った文の両方）")
  func recordsFinishedTranslations() async {
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.count == 1)
    let saved = history.stored.first
    #expect(saved?.source == "Thanks.")
    #expect(saved?.target == "ja")
    #expect(saved?.candidates.map(\.text) == ["ありがとう。", "ありがとうございます。"])
    #expect(saved?.note == "解説")
    #expect(history.decisions.last?.allowsHistory == true)

    coordinator.translateTyped("Good morning.")
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.map(\.source) == ["Good morning.", "Thanks."])
    #expect(presenter.lastHistory?.items.map(\.title) == ["Good morning.", "Thanks."])
    #expect(presenter.lastHistory?.selectedID == history.stored.first?.id)
  }

  @Test("TRN-12: 履歴を残さない設定なら保存せず、一覧の代わりに案内を出す")
  func disabledHistoryIsNotRecorded() async {
    history.isEnabled = false
    let coordinator = coordinator()
    coordinator.openWindow()
    coordinator.translateTyped("Good morning.")
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.isEmpty)
    #expect(presenter.lastHistory?.isEnabled == false)
    #expect(presenter.lastHistory?.items.isEmpty == true)
  }

  @Test("TRN-12 / 7章: 前面が除外アプリなら、打った文を送らず、履歴にも残さない")
  func sensitiveStartIsNotRecorded() async {
    // 前面が除外アプリなら、打った文も送らず、履歴にも残さない（機密の判定は保存層でも行う）
    let coordinator = TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history, usage: usage,
      sensitivePolicy: { SensitiveInputPolicy(excludedApps: [Self.app]) })
    coordinator.openWindow()

    #expect(coordinator.translateTyped("Good morning."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(sender.requests.isEmpty)
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-06 / 7章: 除外アプリで打ち始めた翻訳は、後で前面が変わっても状況を直近の状況に保存しない")
  func situationOfExcludedStartIsNotRemembered() async {
    let coordinator = TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history, usage: usage,
      sensitivePolicy: { SensitiveInputPolicy(excludedApps: [Self.app]) })
    coordinator.openWindow()
    #expect(coordinator.translateTyped("Good morning."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.isEmpty)

    // 除外していないアプリに移ってから状況を決める
    inspector.targets = [
      FocusedInsertionTarget(id: Self.target, app: "com.example.notes", secureField: .off)
    ]
    #expect(coordinator.applySituation("上司あて"))
    await coordinator.waitForTranslation()

    #expect(sender.rememberedSituations.isEmpty)
  }

  @Test("TRN-12: 履歴を開き直すと送らずに保存した訳案を出し、コピーだけ使える（置き換えない）")
  func reopenedHistoryIsCopyOnly() async {
    let saved = entry()
    history.seed(saved)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()

    coordinator.openHistory(saved.id)

    #expect(sender.requests.isEmpty)
    let content = coordinator.content
    #expect(content?.source == "See you tomorrow.")
    #expect(content?.candidates.map(\.text) == ["また明日。", "また明日お会いしましょう。"])
    #expect(content?.note == "別れのあいさつ")
    #expect(content?.phase == .finished)
    #expect(content?.canReplace == false)
    #expect(content?.sourceKind == .history)
    #expect(presenter.lastHistory?.selectedID == saved.id)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(field.value == Self.value)
    #expect(coordinator.copySelected())
    #expect(presenter.events.contains(.copy("また明日。")))
  }

  @Test("TRN-12: 一覧を読んだ後に履歴を全部消していれば、残っている行を開かずに一覧を読み直す")
  func staleHistoryRowIsNotReopened() async throws {
    let saved = entry()
    history.seed(saved)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    #expect(presenter.lastHistory?.items.count == 1)

    try history.removeAll()
    coordinator.openHistory(saved.id)
    await coordinator.waitForHistory()

    #expect(coordinator.content == nil)
    #expect(presenter.lastHistory?.items.isEmpty == true)
  }

  @Test("TRN-12: 開き直した直後に履歴を全部消したら、訳し直しても消した履歴を保存し直さない")
  func reopenedHistoryIsNotRecordedAfterRemoval() async throws {
    let saved = entry()
    history.seed(saved)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    coordinator.openHistory(saved.id)

    try history.removeAll()
    coordinator.chooseTarget(TextLanguage(rawValue: "fr"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(sender.requests.count == 1)
    #expect(history.stored.isEmpty)
  }

  @Test("TRN-12: 「あたらしく翻訳」で空の状態に戻し、一覧の選択を外す")
  func startNewClearsContent() async {
    let saved = entry()
    history.seed(saved)
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    coordinator.openHistory(saved.id)

    coordinator.startNew()

    #expect(coordinator.content == nil)
    #expect(coordinator.isOpen)
    #expect(presenter.emptyCount == 2)
    #expect(presenter.lastHistory?.selectedID == nil)
  }

  @Test("TRN-12: 閉じた後は一覧を読み直さない。開き直すと読み直す")
  func reloadsOnlyWhileOpen() async {
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    coordinator.close()
    let shown = presenter.events.count

    history.seed(entry())
    coordinator.reloadHistory()
    await coordinator.waitForHistory()

    #expect(presenter.events.count == shown)

    coordinator.openWindow()
    await coordinator.waitForHistory()

    #expect(presenter.lastHistory?.items.count == 1)
  }

  @Test("TRN-12: 一覧の見出しは原文の最初の行で、長ければ40文字で切る")
  func historyTitle() {
    #expect(TranslationCoordinator.historyTitle(of: "  Hello\nWorld") == "Hello")
    let long = String(repeating: "あ", count: 50)
    #expect(
      TranslationCoordinator.historyTitle(of: long) == String(repeating: "あ", count: 40) + "…")
  }

  @Test("TRN-14: 打った文がもう一度試せない理由で断られたら入力欄へ戻す。試せる理由・打ちかけの文・選んだ文では戻さない")
  func restoresTypedSourceWhenRefused() {
    var content = TranslationPanelContent(source: "原文", sourceLanguage: .japanese, target: .english)
    content.sourceKind = .typed
    content.phase = .problem(.budgetUnavailable)
    #expect(content.draftToRestore(over: "") == "原文")
    #expect(content.draftToRestore(over: "打ちかけ") == nil)

    content.phase = .problem(.failed)
    #expect(content.draftToRestore(over: "") == nil)
    content.phase = .finished
    #expect(content.draftToRestore(over: "") == nil)

    content.phase = .problem(.budgetUnavailable)
    content.sourceKind = .selection
    #expect(content.draftToRestore(over: "") == nil)
  }
}
