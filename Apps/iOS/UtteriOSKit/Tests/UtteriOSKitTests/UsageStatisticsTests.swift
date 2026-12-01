import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// iOS の使用量と費用の統計の記録の口（AI-04, AI-08, AC-22）。
/// 整形・書き換えの送信と、結果を保存した音声入力で呼ばれることを確かめる。送信は Stub、記録は `StubUsageEventRecorder` に置き換える
@MainActor
struct UsageStatisticsTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let keyStore = StubAPIKeyStore()
  private let recorder = FakeRecorder()
  private let usage = StubUsageEventRecorder()
  private let spoken = "えーと明日の会議は10時からです"
  private let cloudText = "明日の会議は10時からです。"
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
  }

  private var request: RefinementRequest { RefinementRequest(text: spoken, mode: .natural) }

  /// 既定のモデルの単価（入力 3・出力 15 USD / 100万トークン）を載せた単価表。月次予算は付けない
  private func savePriceTableWithoutBudget() throws {
    var settings = settingsStore.load()
    settings.priceTable = PriceTableSetting(
      currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
      prices: [
        ModelPriceSetting(
          model: AppSettings.defaultRefinementModel, inputPerMillionTokens: 3,
          outputPerMillionTokens: 15)
      ].compactMap { $0 })
    settings.monthlyBudget = nil
    try settingsStore.save(settings)
  }

  private func cloud(
    provider: StubAIProvider, budget: any CloudRefinementBudgetSource, requiresCloud: Bool = false
  ) -> CloudRefinement {
    let date = date
    return CloudRefinement(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
      makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .allowedInput },
      requiresCloud: requiresCloud, usage: usage)
  }

  private func unlimited() -> StubBudgetSource {
    StubBudgetSource(budget: nil, unlimited: true)
  }

  private static func expectNoText(_ events: [UsageEvent]) {
    for event in events {
      #expect(!(event.description + String(reflecting: event)).contains("会議"))
    }
  }

  // MARK: 整形

  @Test("AI-04, AI-08: 月次予算が未設定でも単価表があれば、応答のトークン数から推定費用を記録する（予算の累計には足さない）")
  func recordsEstimatedCostWithoutBudget() async throws {
    try savePriceTableWithoutBudget()
    let usageTokens = TokenUsage(inputTokens: 1000, outputTokens: 200)
    let provider = StubAIProvider(behavior: .respond(cloudText, usage: usageTokens))

    let result = try await cloud(provider: provider, budget: unlimited()).refine(
      request, localRefiner: LocalBasicRefiner())

    #expect(result.route == .cloud)
    let events = usage.events
    // 1000 × 3 + 200 × 15（100万トークンあたり USD）
    #expect(
      events == [
        UsageEvent(
          occurredAt: date, purpose: .refinement, destination: .claude,
          model: AppSettings.defaultRefinementModel, inputTokens: 1000, outputTokens: 200,
          estimatedCost: UsageEvent.EstimatedCost(
            amount: Decimal(string: "0.006")!, currencyCode: "USD",
            priceTableUpdatedOn: UsageDate(year: 2026, month: 10, day: 1)!),
          outcome: .succeeded)
      ])
    Self.expectNoText(events)
  }

  @Test("AI-04, AI-08: 単価表がなければトークン数だけを記録する")
  func recordsTokensWithoutPriceTable() async throws {
    let provider = StubAIProvider(
      behavior: .respond(cloudText, usage: TokenUsage(inputTokens: 10, outputTokens: 4)))

    _ = try await cloud(provider: provider, budget: unlimited()).refine(
      request, localRefiner: LocalBasicRefiner())

    let events = usage.events
    #expect(events.count == 1)
    #expect(events.first?.inputTokens == 10)
    #expect(events.first?.outputTokens == 4)
    #expect(events.first?.estimatedCost == nil)
  }

  @Test("AI-08: 月次予算があれば、予算の台帳に記録した推定費用を記録する")
  func recordsBudgetedCost() async throws {
    try savePriceTableWithoutBudget()
    let provider = StubAIProvider(
      behavior: .respond(cloudText, usage: TokenUsage(inputTokens: 1000, outputTokens: 0)))
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))

    _ = try await cloud(provider: provider, budget: budget).refine(
      request, localRefiner: LocalBasicRefiner())

    #expect(usage.events.first?.estimatedCost?.amount == Decimal(string: "0.003"))
  }

  @Test("iOS-10, AI-08: Claude に限るときは、送って失敗した整形を退避ではなく失敗として記録する")
  func recordsFailureWhenCloudRequired() async throws {
    let provider = StubAIProvider(behavior: .fail(.networkUnavailable))

    _ = try await cloud(provider: provider, budget: unlimited(), requiresCloud: true).refine(
      request, localRefiner: LocalBasicRefiner())
    _ = try await cloud(provider: provider, budget: unlimited()).refine(
      request, localRefiner: LocalBasicRefiner())

    #expect(
      usage.events.map(\.outcome) == [
        .failed(.networkUnavailable), .fellBack(.networkUnavailable),
      ])
  }

  @Test("AC-06, AI-08: 同意がなく送らなかった整形は記録しない")
  func doesNotRecordUnsent() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      false, for: CloudFixtures.claudeConsent)
    let provider = StubAIProvider(behavior: .respond(cloudText))

    _ = try await cloud(provider: provider, budget: unlimited()).refine(
      request, localRefiner: LocalBasicRefiner())

    #expect(usage.events.isEmpty)
  }

  // MARK: 書き換え

  @Test("AI-08: 声で直す書き換えを送ったら、用途を Edit として記録する")
  func recordsRevision() async throws {
    let provider = StubAIProvider(
      behavior: .respond("明日の会議は11時からです。", usage: TokenUsage(inputTokens: 7, outputTokens: 3)))
    let date = date
    let revision = CloudRevision(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: unlimited(),
      makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .allowedInput },
      usage: usage)

    let outcome = try await revision.revise(cloudText, instruction: "11時にして")

    #expect(outcome == .revised("明日の会議は11時からです。"))
    let events = usage.events
    #expect(events.map(\.purpose) == [.edit])
    #expect(events.first?.inputTokens == 7)
    #expect(events.first?.outcome == .succeeded)
    Self.expectNoText(events)
  }

  // MARK: 音声入力の終わり

  @Test("AI-08: 結果を保存した音声入力ごとに、録音の時間と保存した文字数を本文なしで記録する")
  func recordsDictation() async throws {
    let store = SharedResultStore(directory: directory.url)
    let provider = StubAIProvider(behavior: .respond(cloudText))
    let date = date
    let model = RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]),
      cloudRefinement: cloud(provider: provider, budget: unlimited(), requiresCloud: true),
      storage: SharedResultStorage(store: store, sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { date }, usage: usage)

    await model.startRecording()
    recorder.emit(seconds: 1.5)
    model.stopRecording()

    #expect(await waitUntil { model.phase == .idle })
    let usage = usage
    #expect(await waitUntilAsync { usage.events.count == 2 })
    let events = usage.events
    #expect(events.map(\.purpose) == [.refinement, .dictation])
    #expect(
      events.last
        == UsageEvent(
          occurredAt: date, purpose: .dictation, outcome: .succeeded, recordingSeconds: 1.5,
          characterCount: cloudText.count))
    Self.expectNoText(events)
  }
}

extension UsageStatisticsTests {
  @Test("AI-08: 声で直す書き換えは Edit としてだけ記録し、音声入力としては数えない（二重に数えない）")
  func revisionIsNotCountedAsDictation() async throws {
    let store = SharedResultStore(directory: directory.url)
    let original = SessionID()
    try await store.save(
      SharedResult(
        sessionID: original, text: cloudText, createdAt: date,
        configuration: SharedResultConfiguration()),
      expectedRevision: nil)
    let provider = StubAIProvider(behavior: .respond("明日の打ち合わせは10時からです。"))
    let date = date
    let model = RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: [.confirmed("会議を打ち合わせに変えて")]),
      cloudRefinement: cloud(provider: provider, budget: unlimited(), requiresCloud: true),
      cloudRevision: CloudRevision(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: unlimited(),
        makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .allowedInput },
        usage: usage),
      storage: SharedResultStorage(store: store, sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { date }, usage: usage)

    await model.startRecording(sessionID: SessionID(), revising: original)
    recorder.emit(seconds: 1)
    model.stopRecording()

    #expect(await waitUntil { model.phase == .idle })
    #expect(model.failure == nil)
    #expect(usage.events.map(\.purpose) == [.edit])
  }
}

/// 整形と予算の画面の統計の設定（AI-08, AC-22）
@MainActor
struct UsageStatisticsSettingsTests {
  @Test("AI-08: 「統計を記録する」は既定でオンで、オフを保存できる")
  func savesRecordingSetting() throws {
    let defaults = try TemporaryDefaults()
    let store = AppSettingsStore(defaults: defaults.defaults)
    let database = try UtterDatabase.inMemory()
    let model = RefinementSettingsModel(
      store: store, openUsageStore: { MonthlyUsageStore(database: database) })
    #expect(model.form.usageStatisticsEnabled)

    model.form.usageStatisticsEnabled = false

    #expect(model.save())
    #expect(store.load().usageStatisticsEnabled == false)
  }

  @Test("AI-08, AC-22: 「統計を消す」は統計だけを消し、今月の推定費用の累計（予算の判定）は残す")
  func removesStatisticsButKeepsMonthlyUsage() async throws {
    let defaults = try TemporaryDefaults()
    let database = try UtterDatabase.inMemory()
    let monthly = MonthlyUsageStore(database: database)
    let january = try UsageMonth(year: 2027, month: 1)
    try monthly.record(2, currencyCode: "USD", in: january)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let statistics = UsageEventStore(database: database)
    try statistics.record(
      UsageEvent(
        occurredAt: Date(timeIntervalSince1970: 1_800_000_000), purpose: .dictation,
        outcome: .succeeded), calendar: calendar)
    let recorder = UsageEventRecorder(
      isEnabled: { true }, database: { database }, calendar: calendar)
    let model = RefinementSettingsModel(
      store: AppSettingsStore(defaults: defaults.defaults),
      openUsageStore: { monthly }, removeUsageStatistics: { await recorder.removeAll() })

    await model.removeAllUsageStatistics()

    #expect(model.usageStatisticsRemoval == .removed)
    #expect(try statistics.records(from: january, through: january).isEmpty)
    #expect(try monthly.spent(in: january, currencyCode: "USD") == 2)
  }

  @Test("AI-08: 統計を消せなければ、消せなかったと示す")
  func reportsRemovalFailure() async throws {
    let defaults = try TemporaryDefaults()
    let database = try UtterDatabase.inMemory()
    let model = RefinementSettingsModel(
      store: AppSettingsStore(defaults: defaults.defaults),
      openUsageStore: { MonthlyUsageStore(database: database) },
      removeUsageStatistics: { false })

    await model.removeAllUsageStatistics()

    #expect(model.usageStatisticsRemoval == .failed)
    // 画面を開き直したら、前の結果を出し直さない
    model.reload()
    #expect(model.usageStatisticsRemoval == .idle)
  }
}

/// 本体アプリのデータベースを1つの接続で共有する（AI-08）
struct SharedDatabaseOpenerTests {
  private let directory = TemporaryDirectory()

  @Test("AI-08: 何度求めても同じ接続を返し、別の接続で開き直さない")
  func opensOnce() throws {
    let opener = SharedDatabaseOpener(url: directory.url.appending(path: "utter.sqlite"))
    let first = try opener.database()
    try MonthlyUsageStore(database: first).record(
      1, currencyCode: "USD", in: UsageMonth(year: 2027, month: 1))

    let second = try opener.database()

    #expect(
      try MonthlyUsageStore(database: second).spent(
        in: UsageMonth(year: 2027, month: 1), currencyCode: "USD") == 1)
  }
}
