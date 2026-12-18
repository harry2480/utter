import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳の続きの質問の送信の結線（TRN-17, AC-06, AI-04, AI-05, AI-08, CTX-03）。
/// Claude への送信は Stub の送信先に置き換え、ネットワークに出ない
@MainActor
struct TranslationFollowUpPipelineTests {
  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.chat"))
  private static let secure = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .on, secureEventInput: .off, app: "com.example.chat"))

  private let suite: TestDefaults
  private let database: UtterDatabase
  private let usage = StubUsageEventRecorder()

  init() throws {
    suite = try TestDefaults()
    database = try UtterDatabase.inMemory()
  }

  private var store: AppSettingsStore { AppSettingsStore(defaults: suite.defaults) }

  /// 翻訳の条件（同意・予算）がそろった設定
  private static func ready(budgetLimit: Decimal = 10) -> AppSettings {
    var settings = RefinementSettings.ready(budgetLimit: budgetLimit)
    settings.consentState.grant(.transmission(.translation(.claude)))
    return settings
  }

  /// 回答を返す送信先
  private static func answering() -> StubAIStreamingProvider {
    StubAIStreamingProvider(steps: [
      .event(.text("「見てみる」という意味です。")),
      .event(.finished(TokenUsage(inputTokens: 300, outputTokens: 40))),
    ])
  }

  /// 送信先に渡したモデル名の記録
  private final class ModelLog: Sendable {
    private let models = Mutex<[String]>([])
    func append(_ model: String) { models.withLock { $0.append(model) } }
    var all: [String] { models.withLock { $0 } }
  }

  private func pipeline(
    _ settings: AppSettings,
    apiKeyStore: StubAPIKeyStore = RefinementSettings.apiKeyStore(),
    provider: StubAIStreamingProvider = TranslationFollowUpPipelineTests.answering(),
    models: ModelLog = ModelLog()
  ) throws -> TranslationRequestPipeline {
    try store.save(settings)
    let database = database
    return TranslationRequestPipeline(
      settingsStore: store, apiKeyStore: apiKeyStore, database: { database },
      makeProvider: { configuration, _ in
        models.append(configuration.model)
        return provider
      },
      followUpBuilder: TranslationFollowUpPromptBuilder(makeNonce: { "N1" }),
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
  }

  private static let request = TranslationFollowUpRequest(
    source: "Let me take a look at it.", sourceLanguage: .english, targetLanguage: .japanese,
    candidates: [TranslationCandidate(tone: .natural, text: "ちょっと見てみます。")],
    note: "くだけた言い方", question: "「take a look at」の使い方を簡単に解説して")

  /// 送って、届いた出来事をすべて読む。送らなかったら理由を返す
  private func send(
    _ pipeline: TranslationRequestPipeline,
    decision: SensitiveInputDecision = TranslationFollowUpPipelineTests.allowed
  ) async -> Result<[TranslationFollowUpEvent], TranslationProblemError> {
    switch await pipeline.sendFollowUp(
      Self.request, sensitivity: { decision }, didRecord: {})
    {
    case .unavailable(let problem):
      return .failure(TranslationProblemError(problem: problem))
    case .started(let stream):
      var events: [TranslationFollowUpEvent] = []
      for await event in stream { events.append(event) }
      return .success(events)
    }
  }

  @Test("TRN-17, AI-08: 条件がそろえば翻訳のモデルで1回だけ送り、推定費用を累計に、統計を用途「翻訳の質問」で記録する")
  func sendsAndRecordsPurpose() async throws {
    let provider = Self.answering()
    let models = ModelLog()
    var settings = Self.ready()
    settings.translationPreferences.modelTier = .fast
    let events = try await send(pipeline(settings, provider: provider, models: models)).get()

    #expect(provider.callCount == 1)
    #expect(
      events.last
        == .finished(
          TranslationFollowUpAnswer(
            text: "「見てみる」という意味です。", usage: TokenUsage(inputTokens: 300, outputTokens: 40))))
    #expect(models.all == [AppSettings.defaultRefinementModel])
    #expect(try MonthlyUsageStore(database: database).entries().count == 1)
    #expect(usage.events.map(\.purpose) == [.translationFollowUp])
    #expect(usage.events.first?.outcome == .succeeded)
    #expect(usage.events.first?.model == AppSettings.defaultRefinementModel)
    #expect(usage.events.first?.inputTokens == 300)
  }

  @Test("TRN-17, CTX-03: 送る材料に原文・訳案・解説・質問が入り、前面のアプリ・ウィンドウタイトル・スタイル区分は入らない")
  func sendsOnlyMaterial() async throws {
    var settings = Self.ready()
    settings.appStyleOverrides = ["com.example.chat": .technical]
    let provider = Self.answering()
    _ = try await send(pipeline(settings, provider: provider)).get()

    let sent = try #require(provider.receivedRequests.first)
    let body = sent.messages.map(\.content).joined(separator: "\n")
    #expect(body.contains("Let me take a look at it."))
    #expect(body.contains("ちょっと見てみます。"))
    #expect(body.contains("くだけた言い方"))
    #expect(body.contains("「take a look at」の使い方を簡単に解説して"))
    let everything = sent.system + body
    #expect(!everything.contains("com.example"))
    #expect(!everything.contains("開発（"))
  }

  @Test("TRN-17, AC-06: 質問（気軽に聞く）・整形の同意があっても、翻訳の同意がなければ送らない")
  func requiresTranslationConsent() async throws {
    var settings = RefinementSettings.ready()
    settings.consentState.grant(.transmission(.ask(.claude)))
    let provider = Self.answering()

    let result = try await send(pipeline(settings, provider: provider))

    #expect(result == .failure(TranslationProblemError(problem: .consentNotGranted)))
    #expect(provider.callCount == 0)
    #expect(usage.events.isEmpty)
  }

  @Test("TRN-17, TRN-08: API キーが保存されていなければ送らない")
  func requiresAPIKey() async throws {
    let provider = Self.answering()
    let result = try await send(
      pipeline(Self.ready(), apiKeyStore: StubAPIKeyStore(), provider: provider))

    #expect(result == .failure(TranslationProblemError(problem: .apiKeyNotSet)))
    #expect(provider.callCount == 0)
  }

  @Test("TRN-17, AI-04: 予算を確かめられなければ送らない。上限に達するなら送らず、予算超過として記録する")
  func requiresBudget() async throws {
    var settings = Self.ready()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 1000, currencyCode: "JPY")
    settings.yenPerDollar = nil
    let provider = Self.answering()
    #expect(
      try await send(pipeline(settings, provider: provider))
        == .failure(TranslationProblemError(problem: .budgetUnavailable)))
    #expect(provider.callCount == 0)

    let exceeded = Self.answering()
    let events = try await send(pipeline(Self.ready(budgetLimit: 0.000_001), provider: exceeded))
      .get()
    #expect(exceeded.callCount == 0)
    #expect(events == [.failed(.stream(.provider(.budgetExceeded)))])
    #expect(usage.events.first?.purpose == .translationFollowUp)
    #expect(usage.events.first?.outcome == .failed(.budgetExceeded))
  }

  @Test("TRN-17, 7章: 入力先がパスワード欄なら送らない。予算を確かめている間に変わっても、送る直前の判定で送らない")
  func suppressesSensitiveInput() async throws {
    let provider = Self.answering()
    #expect(
      try await send(pipeline(Self.ready(), provider: provider), decision: Self.secure)
        == .failure(TranslationProblemError(problem: .sensitiveInput)))

    var calls = 0
    let start = try await pipeline(Self.ready(), provider: provider).sendFollowUp(
      Self.request,
      sensitivity: {
        calls += 1
        return calls == 1 ? Self.allowed : Self.secure
      }, didRecord: {})
    guard case .unavailable(.sensitiveInput) = start else {
      Issue.record("送らない理由が機密入力になっていない")
      return
    }
    #expect(calls == 2)
    #expect(provider.callCount == 0)
  }

  @Test("TRN-17, AI-08: 途中で止めた質問は、費用が確定してから取り消しとして統計に記録する")
  func stoppedFollowUpIsRecordedAsCancelled() async throws {
    let provider = StubAIStreamingProvider(steps: [
      .event(.text("途中まで")), .event(.usage(TokenUsage(inputTokens: 300, outputTokens: 3))), .hang,
    ])
    let pipeline = try pipeline(Self.ready(), provider: provider)
    let recorded = HandoffChecks()
    let reader = Task {
      guard
        case .started(let stream) = await pipeline.sendFollowUp(
          Self.request, sensitivity: { Self.allowed }, didRecord: { recorded.count += 1 })
      else { return "" }
      var delivered = ""
      for await event in stream {
        if case .partial(let text) = event {
          delivered = text
          withUnsafeCurrentTask { $0?.cancel() }
        }
      }
      return delivered
    }
    #expect(await reader.value == "途中まで")
    for _ in 0..<200 where usage.events.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(usage.events.map(\.purpose) == [.translationFollowUp])
    #expect(usage.events.first?.outcome == .cancelled)
    // 止めた後も、記録を終えたことを知らせる（推定費用を読み直せるように）
    for _ in 0..<200 where recorded.count == 0 {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(recorded.count == 1)
  }

  @Test("TRN-17: 統計の結果の区分。送らずに終えたものは記録しない")
  func followUpOutcome() {
    #expect(
      TranslationRequestPipeline.followUpOutcome(
        .finished(.init(text: "a", usage: nil)), sent: true) == .succeeded)
    #expect(
      TranslationRequestPipeline.followUpOutcome(.failed(.emptyAnswer), sent: true)
        == .failed(.invalidResponse))
    #expect(
      TranslationRequestPipeline.followUpOutcome(.failed(.request(.questionTooLong)), sent: false)
        == nil)
    #expect(
      TranslationRequestPipeline.followUpOutcome(
        .failed(.stream(.consentNotGranted)), sent: false) == nil)
    #expect(TranslationRequestPipeline.followUpOutcome(.partial("a"), sent: true) == .cancelled)
    #expect(TranslationRequestPipeline.followUpOutcome(nil, sent: false) == nil)
  }

  @Test("TRN-17, AI-04: 見込みの使用量は材料を含むプロンプトの分と、回答の上限を予約する")
  func expectedUsage() {
    let builder = TranslationFollowUpPromptBuilder(makeNonce: { "N1" })
    let usage = TranslationRequestPipeline.expectedUsage(for: Self.request, builder: builder)
    #expect(usage.outputTokens == TranslationFollowUpPromptBuilder.maxTokens)
    #expect(usage.inputTokens > Self.request.source.utf8.count)
  }
}
