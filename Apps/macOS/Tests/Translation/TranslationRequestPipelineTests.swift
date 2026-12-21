import Foundation
import Synchronization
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

  @Test("TRN-11, AC-06: 送信を始める前にパネルを閉じた（取り消した）なら、送らない")
  func doesNotSendAfterCancellation() async throws {
    let provider = Self.answering()
    let pipeline = try pipeline(Self.ready(), provider: provider)
    let task = Task { await pipeline.send(Self.request, sensitivity: { Self.allowed }) }
    task.cancel()

    guard case .unavailable(.failed) = await task.value else {
      Issue.record("取り消した後に送信を始めた")
      return
    }
    #expect(provider.callCount == 0)
    #expect(usage.events.isEmpty)
  }

  @Test("AI-04, AI-08: 途中で止めた送信は、費用が確定してから統計に記録し、次の送信はその費用を含めて予算を判定する")
  func stoppedSendSettlesBeforeNextSend() async throws {
    // 1回目は途中まで届いて止まる。2回目は訳案を返す
    let stopped = StubAIStreamingProvider(steps: [
      .event(.text("@@\(Self.nonce):natural\nあり")),
      .event(.usage(TokenUsage(inputTokens: 100, outputTokens: 5))),
      .hang,
    ])
    let providers = Mutex([Self.answering(), stopped])
    try store.save(Self.ready())
    let database = database
    let pipeline = TranslationRequestPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(),
      database: { database }, makeProvider: { _, _ in providers.withLock { $0.removeLast() } },
      builder: TranslationPromptBuilder(makeNonce: { Self.nonce }),
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)

    // パネルと同じく、読む Task を取り消して止める
    let reader = Task {
      guard
        case .started(let first) = await pipeline.send(Self.request, sensitivity: { Self.allowed })
      else { return false }
      for await _ in first {
        withUnsafeCurrentTask { $0?.cancel() }
      }
      return true
    }
    #expect(await reader.value)
    let events = try await send(pipeline).get()

    guard case .finished? = events.last else {
      Issue.record("2回目の訳案が届いていない")
      return
    }
    #expect(stopped.callCount == 1)
    // 統計は送信ごとに別の Task で記録するため、順番は決まらない。2件そろうまで待ってから中身で確かめる
    for _ in 0..<200 where usage.events.count < 2 {
      try await Task.sleep(for: .milliseconds(10))
    }
    let outcomes = usage.events.map(\.outcome)
    #expect(outcomes.count == 2)
    #expect(outcomes.contains(.cancelled))
    #expect(outcomes.contains(.succeeded))
    // 止めた送信の推定費用も累計に入っている（2回目だけの費用より多い）。累計は2回目の送信の前に確定している
    let total = try MonthlyUsageStore(database: database).entries().reduce(Decimal(0)) {
      $0 + $1.amount
    }
    let secondOnly =
      usage.events.first { $0.outcome == .succeeded }?.estimatedCost?.amount ?? 0
    #expect(total > secondOnly)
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

  @Test("ASK-09, AC-06: 聞くパネルから渡したときも、質問の送信の同意では翻訳を送らない")
  func askConsentDoesNotSendTranslation() async throws {
    var settings = RefinementSettings.ready()
    settings.consentState.grant(.transmission(.ask(.claude)))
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

  @Test("TRN-15: キーフレーズを求める依頼は、書き方の指示とキーフレーズの分の出力も見込んで予算を予約する")
  func expectedUsageIncludesKeyPhrases() {
    let without = Self.request
    let with = TranslationRequest(
      source: "Thanks.", sourceLanguage: .english, targetLanguage: .japanese, tones: [.natural],
      includesKeyPhrases: true)
    let plain = TranslationRequestPipeline.expectedUsage(for: without, maxOutputTokens: 4_096)
    let phrases = TranslationRequestPipeline.expectedUsage(for: with, maxOutputTokens: 4_096)

    #expect(
      phrases.outputTokens
        == plain.outputTokens + TranslationKeyPhraseLimits.outputTokenAllowance)
    #expect(phrases.inputTokens > plain.inputTokens)
  }

  @Test("TRN-19, AI-05: URL 翻訳は、入力を2回分にし、読む本文の上限と道具の分を足し、出力は全文訳の上限で予算を予約する")
  func expectedUsageForPage() {
    let page = TranslationRequest(
      source: "https://example.com/post", sourceLanguage: nil, targetLanguage: .japanese,
      kind: .readPage)
    let (messages, _) = TranslationPromptBuilder().messages(page)
    let promptBytes =
      messages.system.utf8.count + messages.messages.reduce(0) { $0 + $1.content.utf8.count }
    let usage = TranslationRequestPipeline.expectedUsage(for: page, maxOutputTokens: 4_096)

    // 少なめに見積もらないことを、固定の下限で確かめる
    #expect(usage.inputTokens >= 2 * promptBytes + 30_000 + 3_000)
    #expect(usage.outputTokens == TranslationPageLimits.maxOutputTokens)
  }

  @Test("TRN-19: リンクのページを読む確認を、次からの既定として保存する")
  func remembersPageReadingConfirmed() throws {
    var settings = Self.ready()
    settings.translationPreferences.lastTarget = "es"
    let pipeline = try pipeline(settings)
    #expect(!pipeline.preferences().pageReadingConfirmed)

    pipeline.rememberPageReadingConfirmed()
    pipeline.rememberPageReadingConfirmed()
    #expect(store.load().translationPreferences.pageReadingConfirmed)
    // ほかの設定は残す
    #expect(store.load().translationPreferences.lastTarget == "es")
    #expect(pipeline.preferences().pageReadingConfirmed)
  }

  @Test("TRN-15: キーフレーズのカードの開閉を、ほかの設定を残したまま次回の初期値として保存する")
  func remembersKeyPhrasesExpanded() throws {
    var settings = Self.ready()
    settings.translationPreferences.lastTarget = "es"
    // 既定（閉じる）と違う値から始め、保存しないと通らないようにする
    settings.translationPreferences.keyPhrasesExpanded = true
    let pipeline = try pipeline(settings)
    #expect(pipeline.preferences().keyPhrasesExpanded)
    pipeline.rememberKeyPhrasesExpanded(false)

    let saved = store.load()
    #expect(!saved.translationPreferences.keyPhrasesExpanded)
    #expect(saved.translationPreferences.showsKeyPhrases)
    #expect(saved.translationPreferences.lastTarget == "es")
    #expect(!pipeline.preferences().keyPhrasesExpanded)
  }

  @Test("TRN-06, #442: パネルで決めた状況を、ほかの設定を残したまま直近の状況の先頭に保存する")
  func remembersSituation() throws {
    var settings = Self.ready()
    settings.translationPreferences.lastTarget = "es"
    let pipeline = try pipeline(settings)
    pipeline.rememberSituation(" 上司あて ")
    pipeline.rememberSituation("同僚あて")

    let saved = store.load()
    #expect(saved.translationPreferences.recentSituations == ["同僚あて", "上司あて"])
    #expect(saved.translationPreferences.lastTarget == "es")
    #expect(saved.consentState == settings.consentState)
    #expect(pipeline.preferences().recentSituations == ["同僚あて", "上司あて"])
  }

  // MARK: AI モデル（TRN-16）

  private static let accurateModel = "claude-sonnet-5-5"

  /// 高精度の単価（高速の10倍）も単価表に載せた設定
  private static func readyWithAccuratePrice(tier: TranslationModelTier) -> AppSettings {
    var settings = Self.ready()
    settings.translationPreferences.modelTier = tier
    settings.translationPreferences.accurateModel = accurateModel
    settings.priceTable = PriceTableSetting(
      currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
      prices: [
        ModelPriceSetting(
          model: AppSettings.defaultRefinementModel, inputPerMillionTokens: 1,
          outputPerMillionTokens: 5),
        ModelPriceSetting(
          model: accurateModel, inputPerMillionTokens: 10, outputPerMillionTokens: 50),
      ].compactMap { $0 })
    return settings
  }

  /// 送信先に渡したモデル名の記録
  private final class ModelLog: Sendable {
    private let models = Mutex<[String]>([])
    func append(_ model: String) { models.withLock { $0.append(model) } }
    var all: [String] { models.withLock { $0 } }
  }

  /// 送信先に渡したモデル名を記録する送信の結線
  private func recordingPipeline(_ settings: AppSettings, models: ModelLog) throws
    -> TranslationRequestPipeline
  {
    try store.save(settings)
    let database = database
    let provider = Self.answering()
    return TranslationRequestPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(), database: { database },
      makeProvider: { configuration, _ in
        models.append(configuration.model)
        return provider
      },
      builder: TranslationPromptBuilder(makeNonce: { Self.nonce }),
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
  }

  @Test("TRN-16: 高速は整形用モデル名、高精度は高精度のモデル名で送り、統計にもそのモデルを記録する")
  func sendsWithChosenModel() async throws {
    let fastModels = ModelLog()
    _ = try await send(
      recordingPipeline(Self.readyWithAccuratePrice(tier: .fast), models: fastModels)
    )
    .get()
    #expect(fastModels.all == [AppSettings.defaultRefinementModel])
    #expect(usage.events.last?.model == AppSettings.defaultRefinementModel)

    let accurateModels = ModelLog()
    _ = try await send(
      recordingPipeline(Self.readyWithAccuratePrice(tier: .accurate), models: accurateModels)
    ).get()
    #expect(accurateModels.all == [Self.accurateModel])
    #expect(usage.events.last?.model == Self.accurateModel)
  }

  @Test("TRN-16, AI-05: 推定費用は選んだモデルの単価で求める")
  func costFollowsChosenModel() async throws {
    let models = ModelLog()
    _ = try await send(recordingPipeline(Self.readyWithAccuratePrice(tier: .fast), models: models))
      .get()
    let fast = try #require(usage.events.last?.estimatedCost?.amount)
    _ = try await send(
      recordingPipeline(Self.readyWithAccuratePrice(tier: .accurate), models: models)
    ).get()
    let accurate = try #require(usage.events.last?.estimatedCost?.amount)
    // 入力100・出力20トークン。高速は 1・5 ドル、高精度は 10・50 ドル（100万トークンあたり）
    #expect(fast == Decimal(string: "0.0002"))
    #expect(accurate == Decimal(string: "0.002"))
  }

  @Test("TRN-16, AI-04: 予算を設定していて、単価表に高精度のモデルがなければ、高精度では送らない")
  func accurateModelNeedsPrice() async throws {
    var settings = Self.ready()
    settings.translationPreferences.modelTier = .accurate
    let provider = Self.answering()
    let events = try await send(pipeline(settings, provider: provider)).get()
    // 予算の予約で単価を推定できず、送る前に止まる（パネルには「予算を確かめられない」と出す）
    guard case .failed(let failure)? = events.last else {
      Issue.record("送らなかった理由が届いていない")
      return
    }
    #expect(failure == .stream(.provider(.budgetUnverifiable)))
    #expect(TranslationProblem(failure) == .budgetUnavailable)
    #expect(provider.callCount == 0)
  }

  @Test("TRN-16: 調整パネルの値を、ほかの設定を残したまま保存する")
  func remembersAdjustOptions() throws {
    var settings = Self.ready()
    settings.translationPreferences.tones = ["casual"]
    let pipeline = try pipeline(settings)
    var options = TranslationAdjustOptions()
    options.modelTier = .accurate
    options.style = .literal
    options.reading = .hiragana
    options.sendsOnEnter = false
    pipeline.rememberAdjustOptions(options)

    let saved = store.load().translationPreferences
    #expect(TranslationAdjustOptions(saved) == options)
    #expect(saved.tones == ["casual"])
    #expect(pipeline.preferences().modelTier == .accurate)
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
    #expect(
      TranslationRequestPipeline.usageOutcome(
        .failed(.stream(.pageUnavailable(.notAccessible))), sent: true)
        == .failed(.invalidResponse))
    // URL 翻訳の全文訳が応答の上限で切れた途中までの訳は、打ち切りとして数える（TRN-19）
    let truncatedPage = TranslationEvent.finished(
      TranslationResult(
        candidates: [.init(tone: .natural, text: "訳")], note: TranslationPageLimits.truncatedNote,
        backTranslation: nil, usage: nil, isTruncated: true))
    #expect(
      TranslationRequestPipeline.usageOutcome(truncatedPage, sent: true)
        == .failed(.invalidResponse))
    // 解説に同じ文が入っただけの訳は、成功として数える
    let quotedNote = TranslationEvent.finished(
      TranslationResult(
        candidates: [.init(tone: .natural, text: "訳")],
        note: "「\(TranslationPageLimits.truncatedNote)」という表現を使いました。", backTranslation: nil,
        usage: nil))
    #expect(TranslationRequestPipeline.usageOutcome(quotedNote, sent: true) == .succeeded)
    #expect(TranslationRequestPipeline.usageOutcome(nil, sent: true) == .cancelled)
    #expect(TranslationRequestPipeline.usageOutcome(nil, sent: false) == nil)
  }
}

/// 送らなかった理由を `Result` で比べるための包み
struct TranslationProblemError: Error, Equatable {
  let problem: TranslationProblem
}
