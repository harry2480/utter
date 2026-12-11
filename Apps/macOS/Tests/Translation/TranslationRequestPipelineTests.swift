import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳の送信の結線（2.8節 TRN-07・08, AC-06, AI-04, AI-05, AI-08, CTX-03, #441）。
/// Claude への送信は Stub の送信先に置き換え、ネットワークに出ない
@MainActor
struct TranslationRequestPipelineTests {
  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.chat"))
  private static let secure = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .on, secureEventInput: .off, app: "com.example.chat"))
  nonisolated private static let nonce = "N1"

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

  /// 訳案を返す送信先
  private static func answering() -> StubAIStreamingProvider {
    StubAIStreamingProvider(steps: [
      .event(.text("@@\(nonce):natural\nありがとう。\n@@\(nonce):note\n解説\n")),
      .event(.finished(TokenUsage(inputTokens: 100, outputTokens: 20))),
    ])
  }

  private func pipeline(
    _ settings: AppSettings,
    apiKeyStore: StubAPIKeyStore = RefinementSettings.apiKeyStore(),
    provider: StubAIStreamingProvider = TranslationRequestPipelineTests.answering()
  ) throws -> TranslationRequestPipeline {
    try store.save(settings)
    let database = database
    return TranslationRequestPipeline(
      settingsStore: store, apiKeyStore: apiKeyStore, database: { database },
      makeProvider: { _, _ in provider },
      builder: TranslationPromptBuilder(makeNonce: { Self.nonce }),
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
  }

  private static let request = TranslationRequest(
    source: "Thanks.", sourceLanguage: .english, targetLanguage: .japanese, tones: [.natural])

  /// 送って、届いた出来事をすべて読む。送らなかったら理由を返す
  private func send(
    _ pipeline: TranslationRequestPipeline,
    decision: SensitiveInputDecision = TranslationRequestPipelineTests.allowed
  ) async -> Result<[TranslationEvent], TranslationProblemError> {
    switch await pipeline.send(Self.request, sensitivity: { decision }) {
    case .unavailable(let problem):
      return .failure(TranslationProblemError(problem: problem))
    case .started(let stream):
      var events: [TranslationEvent] = []
      for await event in stream { events.append(event) }
      return .success(events)
    }
  }

  @Test("TRN-07, AC-06: 翻訳の同意・API キー・予算がそろえば Claude へ1回だけ送り、統計と推定費用を記録する")
  func sendsWhenEverythingIsReady() async throws {
    let provider = Self.answering()
    let events = try await send(pipeline(Self.ready(), provider: provider)).get()

    #expect(provider.callCount == 1)
    guard case .finished(let result)? = events.last else {
      Issue.record("訳案が届いていない")
      return
    }
    #expect(result.candidates == [TranslationCandidate(tone: .natural, text: "ありがとう。")])
    #expect(try MonthlyUsageStore(database: database).entries().count == 1)
    #expect(usage.events.map(\.purpose) == [.translation])
    #expect(usage.events.first?.outcome == .succeeded)
    #expect(usage.events.first?.inputTokens == 100)
  }

  @Test("AC-06: 整形・Edit Mode の送信に同意していても、翻訳の送信に同意していなければ送らない")
  func requiresTranslationConsent() async throws {
    var settings = RefinementSettings.ready()
    settings.consentState.grant(.transmission(.editSelection(.claude)))
    let provider = Self.answering()

    let result = try await send(pipeline(settings, provider: provider))

    #expect(result == .failure(TranslationProblemError(problem: .consentNotGranted)))
    #expect(provider.callCount == 0)
    #expect(usage.events.isEmpty)
  }

  @Test("TRN-08: API キーが保存されていなければ送らない")
  func requiresAPIKey() async throws {
    let provider = Self.answering()
    let result = try await send(
      pipeline(Self.ready(), apiKeyStore: StubAPIKeyStore(), provider: provider))

    #expect(result == .failure(TranslationProblemError(problem: .apiKeyNotSet)))
    #expect(provider.callCount == 0)
  }

  @Test("7章: 入力先がパスワード欄なら送らない")
  func suppressesSensitiveInput() async throws {
    let provider = Self.answering()
    let result = try await send(pipeline(Self.ready(), provider: provider), decision: Self.secure)

    #expect(result == .failure(TranslationProblemError(problem: .sensitiveInput)))
    #expect(provider.callCount == 0)
  }

  @Test("7章: 予算を確かめている間に入力先がパスワード欄になったら、送る直前の判定で気づいて送らない")
  func rechecksSensitivityAfterBudget() async throws {
    let provider = Self.answering()
    let pipeline = try pipeline(Self.ready(), provider: provider)
    var calls = 0
    let start = await pipeline.send(
      Self.request,
      sensitivity: {
        calls += 1
        return calls == 1 ? Self.allowed : Self.secure
      })

    guard case .unavailable(.sensitiveInput) = start else {
      Issue.record("送らない理由が機密入力になっていない")
      return
    }
    #expect(calls == 2)
    #expect(provider.callCount == 0)
  }

  @Test("AI-04, AI-05: 円の予算をドルに直すレートがなく、予算を確かめられなければ送らない")
  func requiresBudget() async throws {
    var settings = Self.ready()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 1000, currencyCode: "JPY")
    settings.yenPerDollar = nil
    let provider = Self.answering()

    let result = try await send(pipeline(settings, provider: provider))

    #expect(result == .failure(TranslationProblemError(problem: .budgetUnavailable)))
    #expect(provider.callCount == 0)
  }

  @Test("AI-04: 月次予算の上限に達するなら送らず、予算超過として記録する")
  func budgetExceeded() async throws {
    let provider = Self.answering()
    let events = try await send(pipeline(Self.ready(budgetLimit: 0.000_001), provider: provider))
      .get()

    #expect(provider.callCount == 0)
    #expect(events == [.failed(.stream(.provider(.budgetExceeded)))])
    #expect(usage.events.first?.outcome == .failed(.budgetExceeded))
  }

  @Test("AI-08: 応答が訳案として使えなければ、検証の失敗として記録する")
  func recordsValidationFailure() async throws {
    let provider = StubAIStreamingProvider(steps: [
      .event(.text("訳しました")), .event(.finished(nil)),
    ])
    let events = try await send(pipeline(Self.ready(), provider: provider)).get()

    guard case .failed(.validation)? = events.last else {
      Issue.record("検証の失敗になっていない")
      return
    }
    #expect(usage.events.first?.outcome == .failed(.validationFailed))
  }

  @Test("CTX-03: 送ってよい文脈は、前面のアプリのスタイル区分（使う設定のときだけ）と辞書語だけ")
  func context() async throws {
    var settings = Self.ready()
    settings.appStyleOverrides = ["com.example.chat": .technical]
    let pipeline = try pipeline(settings)

    #expect(await pipeline.context(forApp: "com.example.chat").style == .technical)

    settings.translationPreferences.usesAppStyle = false
    try store.save(settings)
    #expect(await pipeline.context(forApp: "com.example.chat").style == nil)
  }

  @Test("#441: パネルで選んだ訳す先を、次回の初期値として保存する")
  func remembersTarget() throws {
    let pipeline = try pipeline(Self.ready())
    pipeline.rememberTarget(.korean)

    #expect(store.load().translationPreferences.lastTarget == "ko")
    #expect(pipeline.preferences().lastTarget == "ko")
  }

  @Test("AI-08: 統計の結果の区分。送らずに終えたものは記録しない")
  func usageOutcome() {
    let finished = TranslationEvent.finished(
      TranslationResult(candidates: [], note: nil, backTranslation: nil, usage: nil))
    #expect(TranslationRequestPipeline.usageOutcome(finished, sent: true) == .succeeded)
    #expect(
      TranslationRequestPipeline.usageOutcome(.failed(.stream(.provider(.timeout))), sent: true)
        == .failed(.timeout))
    #expect(
      TranslationRequestPipeline.usageOutcome(.failed(.stream(.provider(.timeout))), sent: false)
        == nil)
    #expect(
      TranslationRequestPipeline.usageOutcome(.failed(.stream(.consentNotGranted)), sent: false)
        == nil)
    #expect(TranslationRequestPipeline.usageOutcome(nil, sent: true) == .cancelled)
    #expect(TranslationRequestPipeline.usageOutcome(nil, sent: false) == nil)
  }
}

/// 送らなかった理由を `Result` で比べるための包み
struct TranslationProblemError: Error, Equatable {
  let problem: TranslationProblem
}
