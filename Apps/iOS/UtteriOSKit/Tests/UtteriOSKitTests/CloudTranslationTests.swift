import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

@testable import UtteriOSKit

/// 翻訳タブの送信の口（iTRN-02・03・06・07）。翻訳への同意・API キー・予算がそろったときだけ Claude へ1回送り、
/// 統計には本文を含まない数だけを記録する。ネットワークに出ない（Stub の送信先を使う）
@MainActor
struct CloudTranslationTests {
  private nonisolated static let nonce = "N1"
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let keyStore = StubAPIKeyStore()
  private let recorder = RecordedUsage()
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings())
  }

  private static func marker(_ id: String) -> String { "@@\(nonce):\(id)" }

  /// 自然・ていねいの訳案と解説の応答
  private static let response =
    "\(marker("natural"))\nありがとう。\n\(marker("polite"))\nありがとうございます。\n\(marker("note"))\nお礼の言い方です。\n"

  private static let request = TranslationRequest(
    source: "Thanks.", sourceLanguage: .english, targetLanguage: .japanese,
    tones: [.natural, .polite])

  private func translation(
    provider: StubAIStreamingProvider, budgetSource: any CloudRefinementBudgetSource,
    models: SentModels? = nil
  ) -> CloudTranslation {
    let date = date
    return CloudTranslation(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budgetSource,
      makeProvider: { configuration, _ in
        models?.append(configuration.model)
        return provider
      },
      date: { date }, sensitivity: { .allowedInput }, usage: recorder,
      makeNonce: { Self.nonce })
  }

  private func grant(_ scope: ConsentScope) throws {
    try ConsentSettingsController(store: settingsStore).setGranted(true, for: scope)
  }

  private func readyToSend() throws {
    try grant(.transmission(.translation(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
  }

  private static func events<Event>(_ start: CloudTranslationStart<Event>) async -> [Event] {
    guard case .started(let stream) = start else { return [] }
    var events: [Event] = []
    for await event in stream { events.append(event) }
    return events
  }

  // MARK: 送らない

  @Test("iTRN-02 / AC-06: 翻訳への同意がなければ送らない。整形の同意だけでも送らない")
  func requiresTranslationConsent() async throws {
    try keyStore.save(APIKey("sk-ant-test"))
    try grant(.transmission(.textRefinement(.claude)))
    let provider = StubAIStreamingProvider.chunks([Self.response])
    let budget = StubBudgetSource(budget: nil, unlimited: true)
    let translation = translation(provider: provider, budgetSource: budget)

    guard case .unavailable(let reason) = await translation.translate(Self.request) else {
      Issue.record("送ってしまった")
      return
    }
    #expect(reason == .consentNotGranted)
    #expect(provider.callCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("iTRN-02: API キーがなければ、予算を確かめずに送らない")
  func requiresAPIKey() async throws {
    try grant(.transmission(.translation(.claude)))
    let provider = StubAIStreamingProvider.chunks([Self.response])
    let budget = StubBudgetSource(budget: nil, unlimited: true)

    guard
      case .unavailable(let reason) = await translation(provider: provider, budgetSource: budget)
        .translate(Self.request)
    else {
      Issue.record("送ってしまった")
      return
    }
    #expect(reason == .apiKeyNotSet)
    #expect(provider.callCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("iTRN-02 / AI-04: 月次予算を設定していて上限を確かめられなければ送らない")
  func requiresBudgetWhenSet() async throws {
    try readyToSend()
    var settings = settingsStore.load()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 10, currencyCode: "USD")
    try settingsStore.save(settings)
    let provider = StubAIStreamingProvider.chunks([Self.response])

    guard
      case .unavailable(let reason) = await translation(
        provider: provider, budgetSource: StubBudgetSource(budget: nil)
      ).translate(Self.request)
    else {
      Issue.record("送ってしまった")
      return
    }
    #expect(reason == .budgetUnavailable(.notConfigured))
    #expect(provider.callCount == 0)
  }

  // MARK: 送る

  @Test("iTRN-01・07: そろえば1回だけ送り、訳案が届く。統計には翻訳として本文なしで記録する")
  func translatesAndRecordsUsage() async throws {
    try readyToSend()
    let provider = StubAIStreamingProvider.chunks(
      [Self.response], usage: TokenUsage(inputTokens: 10, outputTokens: 20))
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    let translation = translation(provider: provider, budgetSource: budget)

    let events = await Self.events(await translation.translate(Self.request))
    await translation.waitForPreviousSend()

    guard case .finished(let result)? = events.last else {
      Issue.record("訳案が届かなかった: \(events)")
      return
    }
    #expect(result.candidates.map(\.text) == ["ありがとう。", "ありがとうございます。"])
    #expect(provider.callCount == 1)
    #expect(await budget.finishCount == 1)
    let recorded = recorder.events
    #expect(recorded.map(\.purpose) == [.translation])
    #expect(recorded.first?.outcome == .succeeded)
    #expect(recorded.first?.inputTokens == 10)
  }

  @Test("iTRN-05: 調整で高精度を選ぶと、高精度のモデル名で送る")
  func usesAccurateModel() async throws {
    try readyToSend()
    var settings = settingsStore.load()
    settings.translationPreferences.modelTier = .accurate
    try settingsStore.save(settings)
    let models = SentModels()
    let translation = translation(
      provider: StubAIStreamingProvider.chunks([Self.response]),
      budgetSource: StubBudgetSource(budget: nil, unlimited: true), models: models)

    _ = await Self.events(await translation.translate(Self.request))

    #expect(models.names == [TranslationPreferences.defaultAccurateModel])
  }

  @Test("iTRN-06: 続きの質問を送り、回答が届く。統計には続きの質問として記録する")
  func asksFollowUp() async throws {
    try readyToSend()
    let provider = StubAIStreamingProvider.chunks(["依頼を", "やわらかく伝えます。"])
    let translation = translation(
      provider: provider, budgetSource: StubBudgetSource(budget: nil, unlimited: true))
    let request = TranslationFollowUpRequest(
      source: "Thanks.", sourceLanguage: .english, targetLanguage: .japanese,
      candidates: [TranslationCandidate(tone: .natural, text: "ありがとう。")], note: nil,
      history: [], question: "なぜこう訳したの？")

    let events = await Self.events(await translation.askFollowUp(request))
    await translation.waitForPreviousSend()

    guard case .finished(let answer)? = events.last else {
      Issue.record("回答が届かなかった: \(events)")
      return
    }
    #expect(answer.text == "依頼をやわらかく伝えます。")
    #expect(recorder.events.map(\.purpose) == [.translationFollowUp])
  }

  @Test("TRN-07: 止めると通信を止め、送った後なら取り消しとして記録する")
  func stopsStreaming() async throws {
    try readyToSend()
    let provider = StubAIStreamingProvider(
      steps: [.event(.text("\(Self.marker("natural"))\nあり")), .hang])
    let translation = translation(
      provider: provider, budgetSource: StubBudgetSource(budget: nil, unlimited: true))
    guard case .started(let stream) = await translation.translate(Self.request) else {
      Issue.record("送らなかった")
      return
    }

    // 途中の訳案が届いたら、読む Task を取り消す（画面の「中断」と同じ）
    let (partial, partialSignal) = AsyncStream<Void>.makeStream()
    let reading = Task {
      for await event in stream {
        if case .partial = event { partialSignal.yield() }
      }
    }
    for await _ in partial { break }
    reading.cancel()
    await reading.value
    await translation.waitForPreviousSend()

    #expect(provider.stoppedCount == 1)
    #expect(recorder.events.map(\.outcome) == [.cancelled])
  }

  @Test("TRN-07: 送り始める前に止められたら、送らない")
  func cancelledBeforeSendingDoesNotSend() async throws {
    try readyToSend()
    let provider = StubAIStreamingProvider(steps: [.event(.text("x"))])
    let translation = translation(
      provider: provider, budgetSource: StubBudgetSource(budget: nil, unlimited: true))

    let starting = Task { await translation.translate(Self.request) }
    starting.cancel()
    guard case .unavailable(.cancelled) = await starting.value else {
      Issue.record("止めたのに送った")
      return
    }

    #expect(provider.callCount == 0)
    #expect(recorder.events.isEmpty)
  }

  @Test("TRN-07: 予算の確認の途中で止めた送信が終わるまで、次の送信は予算を確かめない（止めた直後の送り直しを断らない）")
  func nextSendWaitsForStoppedSend() async throws {
    try readyToSend()
    let provider = StubAIStreamingProvider.chunks(
      [Self.response], usage: TokenUsage(inputTokens: 10, outputTokens: 20))
    let budget = GatedBudgetSource()
    let translation = translation(provider: provider, budgetSource: budget)

    let stopped = Task { await translation.translate(Self.request) }
    var began = budget.began.makeAsyncIterator()
    await began.next()
    stopped.cancel()
    let retried = Task { await translation.translate(Self.request) }
    for _ in 0..<100 { await Task.yield() }
    // 止めた送信が予算の確認から戻るまで、送り直しは予算を確かめない
    #expect(budget.beginCount == 1)

    budget.release()
    guard case .unavailable(.cancelled) = await stopped.value else {
      Issue.record("止めたのに送った")
      return
    }
    let events = await Self.events(await retried.value)
    await translation.waitForPreviousSend()
    #expect(budget.beginCount == 2)
    #expect(provider.callCount == 1)
    guard case .finished? = events.last else {
      Issue.record("送り直しの訳案が届かなかった: \(events)")
      return
    }
  }
}

/// 最初の予算の確認を、テストが放すまで止めておく予算の口（月次予算は未設定として扱う）。
/// 止めた送信の取り消しでは戻らない（予約が返る前の状態を作るため）
final class GatedBudgetSource: CloudRefinementBudgetSource {
  let began: AsyncStream<Void>
  private let beganSignal: AsyncStream<Void>.Continuation
  private let count = Mutex(0)
  private let gate = Mutex<(released: Bool, waiting: CheckedContinuation<Void, Never>?)>(
    (false, nil))

  init() {
    (began, beganSignal) = AsyncStream.makeStream()
  }

  var beginCount: Int { count.withLock { $0 } }

  func release() {
    let waiting = gate.withLock { state in
      state.released = true
      defer { state.waiting = nil }
      return state.waiting
    }
    waiting?.resume()
  }

  func begin(
    model: String, maxOutputTokens: Int, request: RefinementRequest, settings: AppSettings,
    at date: Date
  ) async -> CloudRefinementBudgetResult {
    let number = count.withLock { value in
      value += 1
      return value
    }
    if number == 1 {
      await withCheckedContinuation { continuation in
        let released = gate.withLock { state in
          if !state.released { state.waiting = continuation }
          return state.released
        }
        if released { continuation.resume() }
        beganSignal.yield()
      }
    }
    return .unlimited
  }
}

/// 送信先を作ったときのモデル名
final class SentModels: Sendable {
  private let recorded = Mutex<[String]>([])

  var names: [String] { recorded.withLock { $0 } }

  func append(_ model: String) {
    recorded.withLock { $0.append(model) }
  }
}

/// 記録した統計の出来事
final class RecordedUsage: UsageEventRecording {
  private let recorded = Mutex<[UsageEvent]>([])

  var events: [UsageEvent] { recorded.withLock { $0 } }

  func record(_ event: UsageEvent) {
    recorded.withLock { $0.append(event) }
  }
}
