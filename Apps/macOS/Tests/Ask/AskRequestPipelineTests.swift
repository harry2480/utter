import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// 質問の送信の結線（2.9節 ASK-04〜07, AC-06, AI-04, AI-05, AI-08, CTX-03, #446）。
/// Claude への送信は Stub の送信先に置き換え、ネットワークに出ない
@MainActor
struct AskRequestPipelineTests {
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

  /// 質問の条件（同意・予算）がそろった設定
  private static func ready(budgetLimit: Decimal = 10) -> AppSettings {
    var settings = RefinementSettings.ready(budgetLimit: budgetLimit)
    settings.consentState.grant(.transmission(.ask(.claude)))
    return settings
  }

  /// 回答を返す送信先
  private static func answering() -> StubAIStreamingProvider {
    StubAIStreamingProvider(steps: [
      .event(.text("回答です。")),
      .event(.finished(TokenUsage(inputTokens: 100, outputTokens: 20))),
    ])
  }

  private func pipeline(
    _ settings: AppSettings,
    apiKeyStore: StubAPIKeyStore = RefinementSettings.apiKeyStore(),
    provider: StubAIStreamingProvider = AskRequestPipelineTests.answering(),
    models: LockedValue<[String]>? = nil
  ) throws -> AskRequestPipeline {
    try store.save(settings)
    let database = database
    return AskRequestPipeline(
      settingsStore: store, apiKeyStore: apiKeyStore, database: { database },
      makeProvider: { configuration, _ in
        models?.update { $0.append(configuration.model) }
        return provider
      },
      builder: AskPromptBuilder(makeNonce: { "N1" }),
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
  }

  private static let request = AskRequest(question: "説明して")

  /// 送って、届いた出来事をすべて読む。送らなかったら理由を返す
  private func send(
    _ pipeline: AskRequestPipeline,
    decision: SensitiveInputDecision = AskRequestPipelineTests.allowed
  ) async -> Result<[AskEvent], AskProblemError> {
    switch await pipeline.send(Self.request, sensitivity: { decision }) {
    case .unavailable(let problem):
      return .failure(AskProblemError(problem: problem))
    case .started(let stream):
      var events: [AskEvent] = []
      for await event in stream { events.append(event) }
      return .success(events)
    }
  }

  @Test("ASK-05, AC-06: 質問の同意・API キー・予算がそろえば Claude へ1回だけ送り、統計と推定費用を記録する")
  func sendsWhenEverythingIsReady() async throws {
    let provider = Self.answering()
    let events = try await send(pipeline(Self.ready(), provider: provider)).get()

    #expect(provider.callCount == 1)
    guard case .finished(let answer)? = events.last else {
      Issue.record("回答が届いていない")
      return
    }
    #expect(answer.text == "回答です。")
    #expect(try MonthlyUsageStore(database: database).entries().count == 1)
    #expect(usage.events.map(\.purpose) == [.ask])
    #expect(usage.events.first?.outcome == .succeeded)
    #expect(usage.events.first?.inputTokens == 100)
  }

  @Test("AI-07: 聞く設定のモデル名を使い、設定していなければ整形用モデル名を使う")
  func usesAskModel() async throws {
    let models = LockedValue<[String]>([])
    var settings = Self.ready()
    _ = try await send(pipeline(settings, models: models)).get()
    settings.askPreferences.model = "claude-ask"
    _ = try await send(pipeline(settings, models: models)).get()

    #expect(models.value == [settings.refinementModel, "claude-ask"])
  }

  @Test("AC-06: 送信を始める前にパネルを閉じた（取り消した）なら、送らない")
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

  @Test("ASK-05, AI-08: 止めた送信は、届いた使用量で費用が確定してから取り消しとして統計に記録する")
  func stoppedSendIsRecordedAsCancelled() async throws {
    let provider = StubAIStreamingProvider(steps: [
      .event(.usage(TokenUsage(inputTokens: 100, outputTokens: 5))),
      .event(.text("途中まで")),
      .hang,
    ])
    let pipeline = try pipeline(Self.ready(), provider: provider)
    // パネルと同じく、読む Task を取り消して止める
    let reader = Task {
      guard
        case .started(let stream) = await pipeline.send(
          Self.request, sensitivity: { Self.allowed })
      else { return false }
      for await event in stream {
        if case .partial = event { withUnsafeCurrentTask { $0?.cancel() } }
      }
      return true
    }
    #expect(await reader.value)
    for _ in 0..<200 where usage.events.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(usage.events.map(\.outcome) == [.cancelled])
    #expect(try MonthlyUsageStore(database: database).entries().count == 1)
  }

  @Test("AC-06: 整形・Edit Mode・翻訳の送信に同意していても、質問の送信に同意していなければ送らない")
  func requiresAskConsent() async throws {
    var settings = RefinementSettings.ready()
    settings.consentState.grant(.transmission(.editSelection(.claude)))
    settings.consentState.grant(.transmission(.translation(.claude)))
    let provider = Self.answering()

    let result = try await send(pipeline(settings, provider: provider))

    #expect(result == .failure(AskProblemError(problem: .consentNotGranted)))
    #expect(provider.callCount == 0)
    #expect(usage.events.isEmpty)
  }

  @Test("ASK-05: API キーが保存されていなければ送らない")
  func requiresAPIKey() async throws {
    let provider = Self.answering()
    let result = try await send(
      pipeline(Self.ready(), apiKeyStore: StubAPIKeyStore(), provider: provider))

    #expect(result == .failure(AskProblemError(problem: .apiKeyNotSet)))
    #expect(provider.callCount == 0)
  }

  @Test("ASK-04: 前面がパスワード欄なら、打った質問も送らない")
  func suppressesSensitiveInput() async throws {
    let provider = Self.answering()
    let result = try await send(pipeline(Self.ready(), provider: provider), decision: Self.secure)

    #expect(result == .failure(AskProblemError(problem: .sensitiveInput)))
    #expect(provider.callCount == 0)
  }

  @Test("ASK-04: 予算を確かめている間に前面がパスワード欄になったら、送る直前の判定で気づいて送らない")
  func rechecksSensitivityAfterBudget() async throws {
    let provider = Self.answering()
    let pipeline = try pipeline(Self.ready(), provider: provider)
    let calls = LockedValue(0)
    let start = await pipeline.send(
      Self.request,
      sensitivity: {
        calls.update { $0 += 1 }
        return calls.value == 1 ? Self.allowed : Self.secure
      })

    guard case .unavailable(.sensitiveInput) = start else {
      Issue.record("送らない理由が機密入力になっていない")
      return
    }
    #expect(calls.value == 2)
    #expect(provider.callCount == 0)
  }

  @Test("ASK-04: 予算の予約を待つ間に前面がパスワード欄になったら、予約の後の送る直前の判定で気づいて送らない")
  func rechecksSensitivityAfterReservation() async throws {
    let provider = Self.answering()
    let pipeline = try pipeline(Self.ready(), provider: provider)
    // 送信部の2回（予算の確認の前と後）と、送信の処理の予約の前は許可し、予約の後の送る直前だけパスワード欄にする
    let calls = LockedValue(0)
    let start = await pipeline.send(
      Self.request,
      sensitivity: {
        calls.update { $0 += 1 }
        return calls.value <= 3 ? Self.allowed : Self.secure
      })
    guard case .started(let stream) = start else {
      Issue.record("送信を始めていない")
      return
    }
    var events: [AskEvent] = []
    for await event in stream { events.append(event) }

    #expect(events == [.failed(.stream(.sensitiveInputSuppressed))])
    #expect(calls.value == 4)
    #expect(provider.callCount == 0)
    // 予約は取り消し、費用を計上しない
    #expect(try MonthlyUsageStore(database: database).entries().isEmpty)
  }

  @Test("AI-04, AI-05: 円の予算をドルに直すレートがなく、予算を確かめられなければ送らない")
  func requiresBudget() async throws {
    var settings = Self.ready()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 1000, currencyCode: "JPY")
    settings.yenPerDollar = nil
    let provider = Self.answering()

    let result = try await send(pipeline(settings, provider: provider))

    #expect(result == .failure(AskProblemError(problem: .budgetUnavailable)))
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

  @Test("CTX-03: 送ってよい文脈は、前面のアプリのスタイル区分（添える設定のときだけ）だけ")
  func style() throws {
    var settings = Self.ready()
    settings.appStyleOverrides = ["com.example.chat": .technical]
    let pipeline = try pipeline(settings)

    #expect(pipeline.style(forApp: "com.example.chat") == .technical)

    settings.askPreferences.usesAppStyle = false
    try store.save(settings)
    #expect(pipeline.style(forApp: "com.example.chat") == nil)
  }

  @Test("AI-08: 統計の結果の区分。送らずに終えたものは記録しない")
  func usageOutcome() {
    let finished = AskEvent.finished(AskAnswer(text: "回答", usage: nil))
    #expect(AskRequestPipeline.usageOutcome(finished, sent: true) == .succeeded)
    #expect(
      AskRequestPipeline.usageOutcome(.failed(.stream(.provider(.timeout))), sent: true)
        == .failed(.timeout))
    #expect(
      AskRequestPipeline.usageOutcome(.failed(.stream(.provider(.timeout))), sent: false) == nil)
    #expect(
      AskRequestPipeline.usageOutcome(.failed(.stream(.consentNotGranted)), sent: false) == nil)
    #expect(
      AskRequestPipeline.usageOutcome(.failed(.emptyAnswer), sent: true)
        == .failed(.invalidResponse))
    #expect(
      AskRequestPipeline.usageOutcome(.failed(.request(.questionTooLong)), sent: false) == nil)
    #expect(AskRequestPipeline.usageOutcome(nil, sent: true) == .cancelled)
    #expect(AskRequestPipeline.usageOutcome(nil, sent: false) == nil)
  }
}

/// 質問の履歴の読み書き（ASK-08）。端末の中のデータベース（メモリ上）で確かめる
@MainActor
struct AskHistoryAccessorTests {
  private let database: UtterDatabase
  private let settings = LockedValue(AppSettings())
  private let gate = InputHistoryRemovalGate()

  init() throws {
    database = try UtterDatabase.inMemory()
  }

  private func accessor() -> AskHistoryAccessor {
    let database = database
    let settings = settings
    return AskHistoryAccessor(
      settings: { settings.value }, database: { database }, removalGate: gate,
      now: { RefinementSettings.now })
  }

  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.chat"))

  private static let conversation = AskConversation(
    startedAt: RefinementSettings.now,
    turns: [AskConversation.Turn(question: "質問", answer: "回答")])

  @Test("ASK-08: 履歴がオフ（既定）なら保存せず、探しても出さない")
  func disabledByDefault() async throws {
    let accessor = accessor()
    #expect(!accessor.isEnabled)
    await accessor.record(
      Self.conversation, startDecision: Self.allowed, generation: accessor.currentGeneration())

    #expect(try AskHistoryStore(database: database).conversations().isEmpty)
    #expect(await accessor.conversations(matching: "").isEmpty)
  }

  @Test("ASK-08: 履歴がオンなら保存し、探す・1件消すができる")
  func recordsSearchesAndRemoves() async throws {
    settings.update { $0.askHistoryEnabled = true }
    let accessor = accessor()
    await accessor.record(
      Self.conversation, startDecision: Self.allowed, generation: accessor.currentGeneration())

    #expect(await accessor.conversations(matching: "回答").map(\.id) == [Self.conversation.id])
    #expect(await accessor.conversations(matching: "ない言葉").isEmpty)
    #expect(await accessor.remove(Self.conversation.id))
    #expect(await accessor.conversations(matching: "").isEmpty)
  }
}

/// スレッドをまたいで読み書きする値（テストで送信先・設定の読み取りを記録する）
final class LockedValue<Value: Sendable>: Sendable {
  private let mutex: Mutex<Value>

  init(_ value: Value) {
    mutex = Mutex(value)
  }

  var value: Value { mutex.withLock { $0 } }

  func update(_ change: (inout Value) -> Void) {
    mutex.withLock { change(&$0) }
  }
}

/// 送らなかった理由を `Result` で比べるための包み
struct AskProblemError: Error, Equatable {
  let problem: AskProblem
}
