import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 続きの質問（TRN-17）のアプリ側の流れ。候補・送る材料・止める・コピー・履歴の保存と開き直し・下の入力欄の切り替え。
/// AX・ウィンドウ・クラウド AI・データベースは Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationFollowUpFlowTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"
  private static let value = "Hello. Let me take a look at it."

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationFollowUpFlowTests.value,
    selection: FieldSnapshot.Selection(location: 7, length: 25))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationFollowUpFlowTests.target, app: TranslationFollowUpFlowTests.app,
        secureField: .off)
    ],
    recorded: TranslationFollowUpFlowTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let history = StubTranslationHistory()
  let usage = StubTranslationUsage()

  private static let natural = TranslationCandidate(tone: .natural, text: "ちょっと見てみます。")
  private static let polite = TranslationCandidate(tone: .polite, text: "拝見いたします。")
  private static func phrase(_ text: String) -> TranslationKeyPhrase {
    TranslationKeyPhrase(
      phrase: text, isFrequent: false, pronunciation: nil,
      meanings: [.init(partOfSpeech: .idiom, text: "意味")], example: nil, synonyms: [])
  }

  init() {
    sender.events = { request in
      [
        .finished(
          TranslationResult(
            candidates: [Self.natural, Self.polite], note: "くだけた言い方", backTranslation: nil,
            keyPhrases: request.includesKeyPhrases
              ? [Self.phrase("take a look at"), Self.phrase("let me"), Self.phrase("it")] : [],
            usage: nil))
      ]
    }
    sender.followUpEvents = { request in
      [
        .partial("「\(request.question)」"),
        .finished(.init(text: "回答：\(request.question)", usage: nil)),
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

  private func translated(_ coordinator: TranslationCoordinator) async {
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
  }

  // MARK: 候補

  @Test("TRN-17: 候補は固定の文と、キーフレーズの先頭の語（最大2つ・重複なし）の使い方を聞く文。キーフレーズがなければ固定の文だけ")
  func suggestions() {
    #expect(
      TranslationFollowUpSuggestion.suggestions(keyPhrases: [
        Self.phrase("take a look at"), Self.phrase(" take a look at "), Self.phrase("let me"),
        Self.phrase("it"),
      ]) == [.explainMore, .phraseUsage("take a look at"), .phraseUsage("let me")])
    #expect(TranslationFollowUpSuggestion.suggestions(keyPhrases: []) == [.explainMore])
    #expect(TranslationFollowUpSuggestion.explainMore.question == "もう少し詳しく解説して")
    #expect(
      TranslationFollowUpSuggestion.phraseUsage("take a look at").question
        == "「take a look at」の使い方を簡単に解説して")
    // 語は文字列表現に出さない（TRN-11）
    #expect(
      !String(describing: TranslationFollowUpSuggestion.phraseUsage("secret")).contains("secret"))
    #expect(
      !String(reflecting: TranslationFollowUpSuggestion.phraseUsage("secret")).contains("secret"))
    #expect(
      !Mirror(reflecting: TranslationFollowUpSuggestion.phraseUsage("secret")).children
        .contains { String(describing: $0.value).contains("secret") })
  }

  @Test("TRN-17: 候補は訳案が届き終わってから出す。キーフレーズがなくても出す")
  func showsSuggestionsAfterFinished() async {
    sender.storedPreferences.showsKeyPhrases = false
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(presenter.panels.first?.showsFollowUpSuggestions == false)
    #expect(coordinator.content?.showsFollowUpSuggestions == true)
    #expect(coordinator.content?.followUpSuggestions == [.explainMore])
    #expect(coordinator.content?.canAskFollowUp == true)
  }

  // MARK: 送る

  @Test("TRN-17, CTX-03: 前の訳案（原文・訳案・解説）を材料に、選んだ文の入力欄で判定してから1回だけ送り、回答を届いた順に出す")
  func asksWithMaterial() async {
    let coordinator = coordinator()
    await translated(coordinator)
    let suggestion = try? #require(coordinator.content?.followUpSuggestions.last)
    #expect(coordinator.askFollowUp(suggestion ?? .explainMore))
    #expect(coordinator.content?.isAnsweringFollowUp == true)
    // 送っている間は、ほかの送信（言い直し・戻し訳・次の質問）を始めない
    #expect(coordinator.content?.canFollowUp == false)
    #expect(!coordinator.askFollowUp("もう1つ"))
    await coordinator.waitForTranslation()

    #expect(sender.followUpRequests.count == 1)
    let request = sender.followUpRequests.first
    #expect(request?.source == "Let me take a look at it.")
    #expect(request?.candidates == [Self.natural, Self.polite])
    #expect(request?.note == "くだけた言い方")
    #expect(request?.targetLanguage == .japanese)
    #expect(request?.question == "「let me」の使い方を簡単に解説して")
    #expect(request?.history == [])
    // 送る直前の判定は、選択を読んだ入力欄で行う
    #expect(sender.followUpDecisions.allSatisfy { $0.allowsCloudTransmission })
    // 回答は届いた順に出し、最後に全体に替わる
    let answers = presenter.panels.compactMap { $0.followUps.last?.answer }
    #expect(answers.contains("「「let me」の使い方を簡単に解説して」"))
    #expect(coordinator.content?.followUps.last?.answer == "回答：「let me」の使い方を簡単に解説して")
    #expect(coordinator.content?.followUps.last?.state == .finished)
    // 訳案・置き換えの対象は変えない
    #expect(coordinator.content?.applicableCandidate == Self.natural)
  }

  @Test("TRN-17: 続けて質問すると、これまでのやり取りを添える。空・上限を超える質問は送らない")
  func continuesConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(!coordinator.askFollowUp("  \n"))
    #expect(!coordinator.askFollowUp(String(repeating: "あ", count: 2_001)))
    #expect(coordinator.askFollowUp(" もう少し詳しく解説して "))
    await coordinator.waitForTranslation()
    #expect(coordinator.askFollowUp("例文は？"))
    await coordinator.waitForTranslation()

    #expect(sender.followUpRequests.map(\.question) == ["もう少し詳しく解説して", "例文は？"])
    #expect(
      sender.followUpRequests.last?.history == [
        TranslationFollowUpExchange(question: "もう少し詳しく解説して", answer: "回答：もう少し詳しく解説して")
      ])
    #expect(coordinator.content?.followUps.count == 2)
  }

  @Test("TRN-17, AC-06, AI-04, 7章: 同意・API キー・予算がそろわない・機密の入力先なら送らず、やり取りに理由を出す")
  func doesNotSendWhenUnavailable() async {
    for problem in [
      TranslationProblem.consentNotGranted, .apiKeyNotSet, .budgetUnavailable, .budgetExceeded,
    ] {
      let sender = StubTranslationRequestSender()
      sender.events = self.sender.events
      sender.followUpUnavailable = problem
      let coordinator = TranslationCoordinator(
        inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
        permissions: StubPermissions(), clock: StubClock(log: log),
        detector: StubLanguageDetector(.language(.english)), presenter: presenter,
        sender: sender, speaker: StubTranslationSpeaker(), history: history)
      #expect(coordinator.begin() == nil)
      await coordinator.waitForTranslation()
      #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
      await coordinator.waitForTranslation()

      #expect(sender.followUpRequests.isEmpty)
      #expect(coordinator.content?.followUps.last?.state == .failed(problem))
      #expect(coordinator.content?.followUps.last?.answer == "")
      // 送れなかった質問は次の質問に添えない・履歴に残さない
      #expect(coordinator.content?.followUps.last?.isExchange == false)
      #expect(coordinator.content?.canAskFollowUp == true)
    }
    #expect(TranslationProblem.budgetExceeded.settingsDestination == .cloudCost)
  }

  @Test("TRN-17, 7章: 送る前に入力先がパスワード欄になったら送らない")
  func suppressesSensitiveInput() async {
    let coordinator = coordinator()
    await translated(coordinator)
    // 送る直前に安全入力（パスワードの入力など）が始まった
    inspector.secure = .on
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()

    #expect(sender.followUpRequests.isEmpty)
    #expect(sender.followUpDecisions.last?.allowsCloudTransmission == false)
    #expect(coordinator.content?.followUps.last?.state == .failed(.sensitiveInput))
  }

  @Test("TRN-17: 失敗の理由を、同意・キー・予算の設定を開ける形の理由に変える")
  func problemFromFailure() {
    #expect(
      TranslationProblem(TranslationFollowUpFailure.request(.questionTooLong)) == .questionTooLong)
    #expect(
      TranslationProblem(TranslationFollowUpFailure.request(.tooManyTurns)) == .followUpLimitReached
    )
    #expect(
      TranslationProblem(TranslationFollowUpFailure.stream(.consentNotGranted))
        == .consentNotGranted)
    #expect(
      TranslationProblem(TranslationFollowUpFailure.stream(.provider(.budgetExceeded)))
        == .budgetExceeded)
    #expect(
      TranslationProblem(TranslationFollowUpFailure.stream(.sensitiveInputSuppressed))
        == .sensitiveInput)
    #expect(TranslationProblem(TranslationFollowUpFailure.emptyAnswer) == .failed)
  }

  // MARK: 止める・コピー

  @Test("TRN-17: 回答の途中で止めると届いた分を残し、履歴にも届いた分を保存する。止めた後に届いた続きは出さない")
  func stopKeepsDelivered() async {
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }
    #expect(coordinator.content?.followUps.last?.answer == "途中まで")

    coordinator.stopFollowUp()
    sender.openFollowUpStream?.yield(.partial("途中まで、その後"))
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(coordinator.content?.followUps.last?.state == .stopped)
    #expect(coordinator.content?.followUps.last?.answer == "途中まで")
    #expect(coordinator.content?.isSending == false)
    #expect(
      history.stored.first?.followUps == [
        .init(question: "もう少し詳しく解説して", answer: "途中まで")
      ])
    // 止めた回答もコピーできる
    let id = try? #require(coordinator.content?.followUps.last?.id)
    #expect(coordinator.copyFollowUpAnswer(id ?? UUID()))
    #expect(presenter.events.last == .copy("途中まで"))
  }

  @Test("TRN-12・17: 回答が何も届かずに失敗・停止した質問では、履歴を書き戻さない（保持期間を延ばさない）")
  func failedFollowUpWithoutAnswerDoesNotRewriteHistory() async {
    sender.followUpEvents = { _ in [.failed(.stream(.provider(.budgetExceeded)))] }
    let coordinator = coordinator()
    await translated(coordinator)
    await coordinator.waitForHistory()
    #expect(history.decisions.count == 1)

    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.followUps.last?.state == .failed(.budgetExceeded))
    #expect(history.decisions.count == 1)

    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [] }
    #expect(coordinator.askFollowUp("例文を出して"))
    for _ in 0..<200 where coordinator.content?.isAnsweringFollowUp != true { await Task.yield() }
    coordinator.stopFollowUp()
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.followUps.last?.state == .stopped)
    #expect(history.decisions.count == 1)
    #expect(history.stored.first?.followUps == [])
  }

  @Test("TRN-17: 閉じると、回答の途中でも届いた分を履歴に保存する")
  func closeKeepsDelivered() async {
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中")] }
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中" {
      await Task.yield()
    }
    coordinator.close()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps == [.init(question: "もう少し詳しく解説して", answer: "途中")])
  }

  @Test("TRN-17: 回答はコピーだけ使え、届いている途中・回答がないものはコピーしない。⌘C・置き換えは訳案のまま")
  func copiesAnswerOnly() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()
    let id = coordinator.content?.followUps.last?.id ?? UUID()

    #expect(coordinator.copyFollowUpAnswer(id))
    #expect(presenter.events.last == .copy("回答：もう少し詳しく解説して"))
    #expect(!coordinator.copyFollowUpAnswer(UUID()))
    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy(Self.natural.text))
  }

  // MARK: 訳し直し・履歴

  @Test("TRN-17: 訳し直す（訳す先の切り替え）とやり取りを消し、言い直しでは残す")
  func clearsOnRetranslate() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()

    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.followUps.count == 1)

    coordinator.chooseTarget(.korean)
    #expect(coordinator.content?.followUps == [])
    await coordinator.waitForTranslation()
  }

  @Test("TRN-12・17: 質問と回答を訳案と一緒に履歴に保存し、開き直すと出す。続けて質問するとそのやり取りを添える")
  func savesAndReopensHistory() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    let saved = history.stored.first
    #expect(
      saved?.followUps == [.init(question: "もう少し詳しく解説して", answer: "回答：もう少し詳しく解説して")])
    #expect(saved?.candidates.count == 2)

    coordinator.startNew()
    coordinator.openHistory(saved?.id ?? UUID())
    #expect(coordinator.content?.sourceKind == .history)
    #expect(coordinator.content?.followUps.map(\.question) == ["もう少し詳しく解説して"])
    #expect(coordinator.content?.followUps.first?.state == .finished)
    // 開き直しでは送らない
    #expect(sender.followUpRequests.count == 1)

    #expect(coordinator.askFollowUp("例文は？"))
    await coordinator.waitForTranslation()
    #expect(sender.followUpRequests.last?.history.map(\.question) == ["もう少し詳しく解説して"])
    #expect(sender.followUpRequests.last?.source == "Let me take a look at it.")
    await coordinator.waitForHistory()
    #expect(history.stored.first?.id == saved?.id)
    #expect(history.stored.first?.followUps.count == 2)
  }

  @Test("TRN-12・17: 回答の途中で同じ履歴を開き直すと、止めて届いた分を残したやり取りを出し、次の質問に添える")
  func reopeningSameHistoryKeepsStoppedAnswer() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    #expect(coordinator.askFollowUp("次"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }
    coordinator.openHistory(id)
    await coordinator.waitForHistory()

    #expect(coordinator.content?.followUps.map(\.question) == ["最初", "次"])
    #expect(coordinator.content?.followUps.last?.answer == "途中まで")
    // 止めた分を保存してから読み直した一覧で開くため、ほかの履歴と同じく受け終えたやり取りとして出す
    #expect(coordinator.content?.followUps.last?.state == .finished)

    sender.keepsFollowUpOpen = false
    sender.followUpEvents = { request in
      [.finished(.init(text: "回答：\(request.question)", usage: nil))]
    }
    #expect(coordinator.askFollowUp("三つ目"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(sender.followUpRequests.last?.history.map(\.answer) == ["回答：最初", "途中まで"])
    #expect(history.stored.first?.followUps.count == 3)
  }

  @Test("TRN-12・17: 保存を断られた会話は、同じ履歴を開き直しても引き継がず、保存した会話を出す")
  func reopeningDoesNotCarryUnsavedConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    // 機密の入力中に開き直すと、開き直した件は履歴に残さない
    inspector.secure = .on
    coordinator.openHistory(id)
    inspector.secure = .off
    #expect(coordinator.askFollowUp("次"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.followUps.map(\.question) == ["最初", "次"])
    #expect(history.stored.first?.followUps.count == 1)

    coordinator.openHistory(id)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-17: 訳し直し終えた後に、その書き込みを一覧に読み込む前に同じ件を開き直しても、旧版の訳案と会話を出さない")
  func reopeningStaleListAfterRetranslationKeepsNewVersion() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    history.pausesWrites = true
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.target == .korean)

    coordinator.openHistory(id)
    #expect(coordinator.content?.target == .korean)
    #expect(coordinator.content?.followUps.isEmpty == true)

    // 書き込みを終えて読み直した一覧は新しい版
    history.resumeWrites()
    await coordinator.waitForHistory()
    coordinator.openHistory(id)
    #expect(coordinator.content?.target == .korean)
    #expect(coordinator.content?.followUps.isEmpty == true)
  }

  @Test("TRN-12・17: 回答の書き込みを一覧に読み込む前に別の件を経由して開き直しても、保存した会話を出す（保存済みのやり取りを落とさない）")
  func reopeningThroughAnotherEntryKeepsSavedConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let first = history.stored.first?.id ?? UUID()
    #expect(coordinator.translateTyped("Second one."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let second = history.stored.first { $0.id != first }?.id ?? UUID()
    coordinator.openHistory(first)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])

    history.pausesWrites = true
    #expect(coordinator.askFollowUp("二つ目"))
    await coordinator.waitForTranslation()
    // 書き込みを待つ間は、別の件を開かず今の画面のまま
    coordinator.openHistory(second)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初", "二つ目"])

    history.resumeWrites()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.source == "Second one.")
    coordinator.openHistory(first)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初", "二つ目"])
  }

  @Test("TRN-12・17: 履歴をオフにした間の会話は、オンに戻した後の回答でも保存し直さない")
  func historyOffConversationIsNotSavedAfterReenabling() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    history.isEnabled = false
    #expect(coordinator.askFollowUp("オフの間"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    history.isEnabled = true
    coordinator.historySettingsChanged()
    await coordinator.waitForHistory()
    #expect(coordinator.askFollowUp("オンの後"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 履歴をオフにした間の会話は、オンに戻してから消して元に戻しても書き直さない")
  func historyOffConversationIsNotRestoredByUndo() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = coordinator.activeHistoryIDForTesting ?? UUID()

    history.isEnabled = false
    #expect(coordinator.askFollowUp("オフの間"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    history.isEnabled = true
    coordinator.historySettingsChanged()
    await coordinator.waitForHistory()

    coordinator.deleteHistory(id)
    await coordinator.waitForHistory()
    coordinator.undoDeleteHistory()
    await coordinator.waitForHistory()
    // 一覧にあった保存済みの版（オフにする前の会話）だけを書き直す
    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 書き込みを待って別の件を開く間に訳し直しを始めたら、その件を開かず訳し直しを続ける")
  func retranslatingWhileWaitingCancelsPendingOpen() async {
    let coordinator = coordinator()
    await translated(coordinator)
    await coordinator.waitForHistory()
    let first = history.stored.first?.id ?? UUID()
    #expect(coordinator.translateTyped("Second one."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    coordinator.openHistory(first)

    history.pausesWrites = true
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    let second = history.stored.first { $0.id != first }?.id ?? UUID()
    coordinator.openHistory(second)
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()

    history.resumeWrites()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.target == .korean)
    #expect(coordinator.content?.source != "Second one.")
  }

  @Test("TRN-12・17: 書き込みの時点で履歴がオフで断られた翻訳は、オンに戻した後の回答でも保存し直さない")
  func refusedAtWriteIsNotSavedAfterReenabling() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    history.pausesWrites = true
    #expect(coordinator.askFollowUp("書き込み待ち"))
    await coordinator.waitForTranslation()
    history.isEnabled = false
    history.resumeWrites()
    await coordinator.waitForHistory()
    history.isEnabled = true
    #expect(coordinator.askFollowUp("オンの後"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 同じ翻訳の書き込みが積まれている間に先の書き込みが履歴オフで断られたら、オンに戻っても後の書き込みをしない")
  func queuedWritesAfterRefusalAreSkipped() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    history.pausesWrites = true
    #expect(coordinator.askFollowUp("二つ目"))
    await coordinator.waitForTranslation()
    #expect(coordinator.askFollowUp("三つ目"))
    await coordinator.waitForTranslation()
    // 先の書き込みはオフで断られ、後の書き込みの前にオンへ戻す
    history.isEnabled = false
    history.resumeFirstWrite()
    for _ in 0..<200 { await Task.yield() }
    history.isEnabled = true
    history.resumeWrites()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 書き込みが積まれている間に「あたらしく翻訳」で画面を替えても、先の書き込みが断られたら後の書き込みをしない")
  func queuedWritesAfterRefusalAreSkippedAfterStartingNew() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    history.pausesWrites = true
    #expect(coordinator.askFollowUp("二つ目"))
    await coordinator.waitForTranslation()
    #expect(coordinator.askFollowUp("三つ目"))
    await coordinator.waitForTranslation()
    coordinator.startNew()
    history.isEnabled = false
    history.resumeFirstWrite()
    for _ in 0..<200 { await Task.yield() }
    history.isEnabled = true
    history.resumeWrites()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 履歴がオフの間に送った質問は、オンに戻した後に回答が届いても保存しない")
  func questionSentWhileOffIsNotSaved() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    history.isEnabled = false
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中")] }
    #expect(coordinator.askFollowUp("オフの間"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中" {
      await Task.yield()
    }
    history.isEnabled = true
    coordinator.historySettingsChanged()
    sender.openFollowUpStream?.yield(.finished(.init(text: "回答", usage: nil)))
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 訳し直しの保存を断られた（履歴をオフにした）後は、同じ件を開き直すと保存済みの訳案と会話を出す")
  func reopeningAfterRefusedSaveShowsSavedVersion() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    history.isEnabled = false
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    history.isEnabled = true
    coordinator.historySettingsChanged()
    await coordinator.waitForHistory()

    coordinator.openHistory(id)
    #expect(coordinator.content?.target == .japanese)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-12・17: 保存を断られた版を訳し直した後に開き直すと、保存済みの訳案と会話を出す")
  func reopeningAfterUnsavedRetranslationShowsSavedVersion() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    inspector.secure = .on
    coordinator.openHistory(id)
    inspector.secure = .off
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.target == .korean)
    #expect(history.stored.first?.target == TextLanguage.japanese.rawValue)

    coordinator.openHistory(id)
    #expect(coordinator.content?.target == .japanese)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-17: 回答の途中で訳す先を変えると、停止と同じく届いた分を前の版で履歴に保存してから訳し直す")
  func retranslatingWhileAnsweringKeepsDelivered() async {
    let coordinator = coordinator()
    await translated(coordinator)
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    #expect(coordinator.askFollowUp("最初"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }
    sender.events = { _ in [.failed(.stream(.provider(.budgetExceeded)))] }
    coordinator.chooseTarget(.korean)
    sender.openFollowUpStream?.finish()
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.first?.target == TextLanguage.japanese.rawValue)
    #expect(history.stored.first?.followUps == [.init(question: "最初", answer: "途中まで")])
  }

  @Test("TRN-12・17: 履歴をオフにして質問した会話は、オンに戻して同じ件を開き直しても引き継がず、保存した会話を出す")
  func reopeningAfterHistoryOffDoesNotCarryConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    history.isEnabled = false
    #expect(coordinator.askFollowUp("オフの間"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    history.isEnabled = true
    coordinator.historySettingsChanged()
    await coordinator.waitForHistory()

    coordinator.openHistory(id)
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
  }

  @Test("TRN-17: 訳し直しに失敗した後に同じ履歴を開き直したら、保存した訳案と会話を組で出す")
  func reopeningAfterFailedRetranslationKeepsSavedConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    sender.events = { _ in [.failed(.stream(.provider(.timeout)))] }
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.followUps.isEmpty == true)

    coordinator.openHistory(id)
    await coordinator.waitForHistory()

    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
    #expect(coordinator.content?.followUps.first?.answer == "回答：最初")
  }

  @Test("TRN-17: 同じ訳す先で訳し直し、保存と同じ訳案を受けた後に失敗しても、開き直すと保存した会話を出す")
  func reopeningAfterPartiallyFailedRetranslationKeepsSavedConversation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("最初"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let id = history.stored.first?.id ?? UUID()

    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [Self.natural, Self.polite], inProgress: nil, note: nil,
            backTranslation: nil)),
        .failed(.stream(.provider(.timeout))),
      ]
    }
    #expect(coordinator.applySituation("上司に"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
    #expect(coordinator.content?.followUps.isEmpty == true)

    coordinator.openHistory(id)
    await coordinator.waitForHistory()

    #expect(coordinator.content?.followUps.map(\.question) == ["最初"])
    #expect(coordinator.content?.followUps.first?.answer == "回答：最初")
  }

  @Test("TRN-17: 往復数の上限に達したら送らず、やり取りに理由を出す。同じ質問を重ねて出さない")
  func showsReasonWhenTurnLimitReached() async {
    let coordinator = coordinator()
    await translated(coordinator)
    for index in 0..<TranslationFollowUpLimits.maxTurns {
      #expect(coordinator.askFollowUp("質問\(index)"))
      await coordinator.waitForTranslation()
    }
    let sent = sender.followUpRequests.count

    #expect(!coordinator.askFollowUp("もう一つ"))
    #expect(!coordinator.askFollowUp("もう一つ"))

    #expect(sender.followUpRequests.count == sent)
    let reached = TranslationFollowUpTurn.State.failed(.followUpLimitReached)
    #expect(
      coordinator.content?.followUps.filter { $0.state == reached }.map(\.question) == ["もう一つ"])
  }

  @Test("TRN-14・17: 回答を受け終えたら、費用の記録の後に今月の推定費用を読み直す")
  func reloadsUsageAfterFollowUp() async {
    usage.text = "¥120"
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    #expect(coordinator.translateTyped("Let me take a look at it."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let reads = usage.reads

    usage.text = "¥150"
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(usage.reads == reads + 1)
    #expect(
      presenter.events.last(where: { if case .usage = $0 { true } else { false } })
        == .usage("¥150"))
  }

  @Test("TRN-14・17: 回答を途中で止めても、費用の記録の後に今月の推定費用を読み直す")
  func reloadsUsageAfterStoppedFollowUp() async {
    usage.text = "¥120"
    let coordinator = coordinator()
    coordinator.openWindow()
    await coordinator.waitForHistory()
    #expect(coordinator.translateTyped("Let me take a look at it."))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()
    let reads = usage.reads

    usage.text = "¥130"
    sender.keepsFollowUpOpen = true
    sender.followUpEvents = { _ in [.partial("途中まで")] }
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    for _ in 0..<200 where coordinator.content?.followUps.last?.answer != "途中まで" {
      await Task.yield()
    }
    coordinator.stopFollowUp()
    await coordinator.waitForTranslation()
    for _ in 0..<200 where usage.reads == reads { await Task.yield() }
    await coordinator.waitForHistory()

    #expect(usage.reads == reads + 1)
    #expect(
      presenter.events.last(where: { if case .usage = $0 { true } else { false } })
        == .usage("¥130"))
  }

  @Test("TRN-12・17: 履歴がオフなら、質問と回答も残さない")
  func doesNotSaveWhenHistoryDisabled() async {
    history.isEnabled = false
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.askFollowUp("もう少し詳しく解説して"))
    await coordinator.waitForTranslation()
    await coordinator.waitForHistory()

    #expect(history.stored.isEmpty)
  }

  @Test("TRN-11: やり取りの文字列表現に本文を出さない")
  func descriptionsHideText() {
    let turn = TranslationFollowUpTurn(question: "秘密の質問", answer: "秘密の回答", state: .finished)
    var content = TranslationPanelContent(
      source: "秘密の原文", sourceLanguage: .english, target: .japanese)
    content.followUps = [turn]
    for text in [
      String(describing: turn), String(reflecting: turn), String(describing: content),
      String(describing: Mirror(reflecting: turn).children.map(\.value)),
    ] {
      #expect(!text.contains("秘密"))
    }
  }

  // MARK: 下の入力欄

  @Test("TRN-17: 「追加で質問する」で下の入力欄を質問を打つ欄にし、Esc・新しい翻訳・閉じると訳す欄に戻す")
  func composeMode() {
    let model = TranslationPanelModel()
    model.startAskingFollowUp()
    // 訳案が届いていなければ切り替えない
    #expect(model.composeMode == .translate)

    var content = TranslationPanelContent(
      source: "Hello.", sourceLanguage: .english, target: .japanese,
      candidates: [Self.natural], selectedTone: .natural, phase: .finished)
    model.content = content
    let request = model.composeFocusRequest
    model.isAdjustPanelOpen = true
    model.startAskingFollowUp()
    #expect(model.composeMode == .question)
    #expect(!model.isAdjustPanelOpen)
    #expect(model.composeFocusRequest == request + 1)
    #expect(model.composeMode.placeholder != TranslationComposeMode.translate.placeholder)
    #expect(model.composeMode.maxCharacters == TranslationFollowUpLimits.maxQuestionCharacters)

    // Esc で訳す欄に戻す（ウィンドウは閉じない）
    #expect(model.cancelSituationEditing())
    #expect(model.composeMode == .translate)
    #expect(!model.cancelSituationEditing())

    // 往復数の上限に達したら切り替えない
    content.followUps = (0..<TranslationFollowUpLimits.maxTurns).map {
      TranslationFollowUpTurn(question: "q\($0)", answer: "a", state: .finished)
    }
    model.content = content
    model.startAskingFollowUp()
    #expect(model.composeMode == .translate)

    content.followUps = []
    model.content = content
    model.startAskingFollowUp()
    model.reset()
    #expect(model.composeMode == .translate)
  }
}
