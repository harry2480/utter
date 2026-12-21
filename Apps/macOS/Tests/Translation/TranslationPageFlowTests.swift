import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// URL 翻訳（TRN-19）。リンクだけを打った・選んだときに、初めての確認の後でページを読ませて全文訳する流れ。
/// AX・ウィンドウ・クラウド AI は Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationPageFlowTests {
  private static let target = InsertionTargetID(rawValue: "page")
  private static let app = "com.example.browser"
  private static let link = "https://example.com/post"
  private static let summary = TranslationCandidate(
    tone: .natural, text: "# 題名\n\n要約です。\n\n## 要点\n- 点")

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationPageFlowTests.link,
    selection: FieldSnapshot.Selection(location: 0, length: 24))
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationPageFlowTests.target, app: TranslationPageFlowTests.app, secureField: .off)
    ],
    recorded: TranslationPageFlowTests.target)
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let history = StubTranslationHistory()

  init() {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [Self.summary], note: nil, backTranslation: nil, usage: nil))
      ]
    }
  }

  private func coordinator() -> TranslationCoordinator {
    TranslationCoordinator(
      inspector: inspector, field: StubEditField(field: field, target: Self.target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker(), history: history, usage: StubTranslationUsage(),
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  @Test("TRN-19: 初めてリンクを打ったときは、確かめるまで送らない。確かめたら1回だけ送り、次からは確かめない")
  func confirmsBeforeFirstRead() async {
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped(" \(Self.link)\n"))
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .confirmingPage)
    #expect(coordinator.content?.isPage == true)
    #expect(sender.requests.isEmpty)

    coordinator.confirmPageReading()
    await coordinator.waitForTranslation()

    #expect(sender.storedPreferences.pageReadingConfirmed)
    #expect(sender.requests.map(\.kind) == [.readPage])
    #expect(sender.requests.first?.source == Self.link)
    #expect(coordinator.content?.phase == .finished)
    #expect(coordinator.content?.candidates == [Self.summary])

    #expect(coordinator.translateTyped("https://example.org/"))
    await coordinator.waitForTranslation()
    #expect(sender.requests.map(\.kind) == [.readPage, .readPage])
  }

  @Test("TRN-19: ページを読む依頼は、原文の言語を判定せず訳す先の既定で送り、状況・文体・辞書語・キーフレーズ・ヨミガナを添えない")
  func pageRequestShape() async throws {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.storedPreferences.defaultTarget = "ko"
    sender.storedPreferences.reading = .hiragana
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    let request = try #require(sender.requests.first)
    #expect(request.kind == .readPage)
    #expect(request.sourceLanguage == nil)
    #expect(request.targetLanguage == TextLanguage(rawValue: "ko"))
    #expect(request.situation == nil)
    #expect(request.style == nil)
    // リンクだけを送り、辞書語も添えない
    #expect(request.dictionaryTerms.isEmpty)
    #expect(!request.includesKeyPhrases)
    #expect(!request.includesReadings)
    #expect(coordinator.content?.canSpeak == false)
    #expect(coordinator.applySituation("上司あて") == false)
  }

  @Test("TRN-19: リンクの訳は言い直し・戻し訳・わかりやすく・置き換えに使わず、コピーだけ使う")
  func pageIsCopyOnly() async {
    sender.storedPreferences.pageReadingConfirmed = true
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    coordinator.adjust(.shorter)
    coordinator.toggleBackTranslation(.natural)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.canShowPlain == false)
    #expect(coordinator.content?.resultTab == .translation)
    #expect(coordinator.copySelected())
    #expect(presenter.events.contains(.copy(Self.summary.text)))
  }

  @Test("TRN-19: リンクだけを選んで始めても、置き換えずにページを読む")
  func selectedLinkReadsPage() async {
    sender.storedPreferences.pageReadingConfirmed = true
    let coordinator = coordinator()

    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(sender.requests.map(\.kind) == [.readPage])
    #expect(coordinator.content?.canReplace == false)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(field.value == Self.link)
  }

  @Test("TRN-19: ページを読めなかったら、その理由を出し、もう一度試せる")
  func pageUnavailable() async {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.events = { _ in [.failed(.stream(.pageUnavailable(.notAccessible)))] }
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .problem(.pageUnavailable))
    #expect(TranslationProblem.pageUnavailable.canRetry)
    coordinator.retry()
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-19: 確認を保存できなくても、確かめたこの1回は送る")
  func confirmsEvenIfSaveFails() async {
    sender.savesPageReadingConfirmation = false
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    coordinator.confirmPageReading()
    await coordinator.waitForTranslation()

    #expect(sender.requests.map(\.kind) == [.readPage])
    #expect(coordinator.content?.phase == .finished)
  }

  @Test("TRN-19: リンクの訳には続きの質問を出さず、送らない")
  func noFollowUpsForPage() async {
    sender.storedPreferences.pageReadingConfirmed = true
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.showsFollowUpSuggestions == false)
    #expect(coordinator.content?.canAskFollowUp == false)
    #expect(!coordinator.askFollowUp("もっと詳しく"))
    #expect(coordinator.content?.followUps.isEmpty == true)
  }

  @Test("TRN-19: リンクの訳す先は、パネルで直前に選んだ言語を優先する")
  func pageUsesLastTarget() async {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.storedPreferences.lastTarget = "ko"
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    #expect(sender.requests.first?.targetLanguage == TextLanguage(rawValue: "ko"))
  }

  @Test("TRN-19, AI-05: ページを読む送信の予算の見込みは、入力を2回分にし、読んだ本文の上限と道具の分を足す")
  func pageExpectedUsage() {
    let request = TranslationRequest(
      source: Self.link, sourceLanguage: nil, targetLanguage: .japanese, kind: .readPage)
    let (messages, _) = TranslationPromptBuilder().messages(request)
    let promptBytes =
      messages.system.utf8.count + messages.messages.reduce(0) { $0 + $1.content.utf8.count }

    let usage = TranslationRequestPipeline.expectedUsage(for: request, maxOutputTokens: 512)

    #expect(
      usage.inputTokens
        == (promptBytes + 64) * 2 + TranslationPageLimits.maxContentTokens
        + TranslationPageLimits.toolInputAllowance)
    #expect(usage.outputTokens == TranslationPageLimits.maxOutputTokens)
  }

  @Test("TRN-19: リンクでない文はふつうに訳す")
  func plainTextTranslates() async {
    let coordinator = coordinator()
    coordinator.openWindow()

    #expect(coordinator.translateTyped("See https://example.com"))
    await coordinator.waitForTranslation()

    #expect(sender.requests.map(\.kind) == [.translate])
    #expect(coordinator.content?.isPage == false)
  }

  @Test("TRN-19: Claude がページを訳さずに返事を返したら、訳ではなく返事として出す")
  func pageReplyIsNotTranslation() async {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "全文は訳せません。")],
            note: TranslationPageLimits.replyNote, backTranslation: nil, usage: nil))
      ]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.isPageReply == true)
    // 返事も原文と一緒に履歴に残し、開き直したときも注記で返事と分かる
    await coordinator.waitForHistory()
    #expect(history.stored.first?.note == TranslationPageLimits.replyNote)
  }

  @Test("TRN-19: 訳が応答の上限で切れたら続きを訳せ、続きは前回の訳の終わりを添えて送り、届いた続きを後ろにつなげる")
  func continuesTruncatedPage() async {
    sender.storedPreferences.pageReadingConfirmed = true
    let first = TranslationCandidate(tone: .natural, text: "# 題名\n\n前半の段落。")
    sender.events = { request in
      if request.pageContinuation == nil {
        return [
          .finished(
            TranslationResult(
              candidates: [first], note: TranslationPageLimits.truncatedNote,
              backTranslation: nil, usage: nil))
        ]
      }
      return [
        .partial(
          TranslationDraft(
            candidates: [TranslationCandidate(tone: .natural, text: "後半")], inProgress: .natural,
            note: nil, backTranslation: nil)),
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "後半の段落。")], note: nil,
            backTranslation: nil, usage: nil)),
      ]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.canContinuePage == true)

    coordinator.continuePage()
    #expect(coordinator.content?.isContinuingPage == true)
    #expect(coordinator.content?.candidates == [first])
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.kind == .readPage)
    #expect(sender.requests.last?.pageContinuation == first.text)
    #expect(
      coordinator.content?.candidates
        == [TranslationCandidate(tone: .natural, text: "# 題名\n\n前半の段落。\n\n後半の段落。")])
    #expect(coordinator.content?.note == nil)
    #expect(coordinator.content?.phase == .finished)
    #expect(coordinator.content?.canContinuePage == false)
    #expect(coordinator.content?.isContinuingPage == false)
  }

  @Test("TRN-19: 続きを訳せなかったら前回までの訳を残し、もう一度押せる")
  func continuationFailureKeepsText() async {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.events = { request in
      if request.pageContinuation == nil {
        return [
          .finished(
            TranslationResult(
              candidates: [Self.summary], note: TranslationPageLimits.truncatedNote,
              backTranslation: nil, usage: nil))
        ]
      }
      return [.failed(.stream(.refused))]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    coordinator.continuePage()
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.candidates == [Self.summary])
    #expect(coordinator.content?.phase == .finished)
    #expect(
      coordinator.content?.note?.contains(TranslationCoordinator.continuationFailedNote) == true)
    #expect(coordinator.content?.canContinuePage == true)
  }

  @Test("TRN-19: 続きを頼んで返事が返ったら、訳につながずに前回までの訳を残し、もう一度押せる")
  func continuationReplyIsNotJoined() async {
    sender.storedPreferences.pageReadingConfirmed = true
    sender.events = { request in
      if request.pageContinuation == nil {
        return [
          .finished(
            TranslationResult(
              candidates: [Self.summary], note: TranslationPageLimits.truncatedNote,
              backTranslation: nil, usage: nil, isTruncated: true))
        ]
      }
      return [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "続きは訳せません。")],
            note: TranslationPageLimits.replyNote, backTranslation: nil, usage: nil))
      ]
    }
    let coordinator = coordinator()
    coordinator.openWindow()
    #expect(coordinator.translateTyped(Self.link))
    await coordinator.waitForTranslation()

    coordinator.continuePage()
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.candidates == [Self.summary])
    #expect(
      coordinator.content?.note?.contains(TranslationCoordinator.continuationFailedNote) == true)
    #expect(coordinator.content?.canContinuePage == true)
  }

  @Test(
    "TRN-19: 続きは、前回の訳が文の終わりなら段落を空け、文の途中ならそのまま（英字どうしは空白1つで）つなぐ",
    arguments: [
      ("前半の段落。", "後半。", "前半の段落。\n\n後半。"),
      ("次の段", "落。", "次の段落。"),
      ("The quick", "brown fox.", "The quick brown fox."),
      ("前半。\n", "\n", "前半。\n"),
    ])
  func joinsContinuation(_ base: String, _ continuation: String, _ joined: String) {
    #expect(TranslationCoordinator.joinedPage(base, continuation) == joined)
  }
}
