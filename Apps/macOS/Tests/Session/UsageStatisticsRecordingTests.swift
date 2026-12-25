import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

/// 使用量と費用の統計の記録の口（AI-08, AC-22）。整形・クラウド STT・Edit の送信と、音声入力の終わりで呼ばれることを確かめる。
/// 送信は数えるだけの送信部、記録は `StubUsageEventRecorder` に置き換え、ネットワークにもデータベースのファイルにも出ない。
@MainActor
struct UsageStatisticsRecordingTests {
  private static let transcript = "えーと明日の会議は10時からです"
  private static let safeInput = SensitiveInputContext(
    secureField: .off, secureEventInput: .off, app: "com.example.secretapp")
  nonisolated private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))
  /// 単価表の更新日（`RefinementSettings.ready()` と同じ）
  private static let priceTableDay = UsageDate(year: 2026, month: 10, day: 1)!

  private let suite: TestDefaults
  private let database: UtterDatabase
  private let usage = StubUsageEventRecorder()

  init() throws {
    suite = try TestDefaults()
    database = try UtterDatabase.inMemory()
  }

  private var store: AppSettingsStore { AppSettingsStore(defaults: suite.defaults) }

  private func refinementPipeline(
    _ settings: AppSettings, transport: CountingTransport,
    chatGPT: PlanStreamingTransport = PlanStreamingTransport()
  ) throws -> SessionRefinementPipeline {
    try store.save(settings)
    let database = database
    return SessionRefinementPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(), database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(apiKeyStore: keys, configuration: configuration, transport: transport)
      },
      chatGPTAccount: ChatGPTAccountSession(
        store: StubChatGPTAccountStore.signedIn(planUsage: true),
        authClient: StubChatGPTAuthClient()),
      makeChatGPTProvider: { configuration, account in
        ChatGPTPlanProvider(account: account, configuration: configuration, transport: chatGPT)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
  }

  private func refine(_ pipeline: SessionRefinementPipeline) async throws
    -> SessionRefinementResult
  {
    try await pipeline.refine(
      Self.transcript, frontmostApp: "com.example.secretapp", sensitivity: { Self.safeInput })
  }

  /// 記録に本文・前面アプリが含まれない
  private static func expectNoText(_ events: [UsageEvent]) {
    for event in events {
      let text = event.description + String(reflecting: event)
      #expect(!text.contains("会議"))
      #expect(!text.contains("com.example"))
    }
  }

  // MARK: 整形

  @Test("AI-08: Claude の整形を送ったら、トークン数・推定費用・単価表の更新日を記録する")
  func recordsClaudeRefinement() async throws {
    let transport = CountingTransport()
    _ = try await refine(refinementPipeline(RefinementSettings.ready(), transport: transport))

    let events = usage.events
    // 120 トークン × 1 USD + 15 トークン × 5 USD（100万トークンあたり）
    #expect(
      events == [
        UsageEvent(
          occurredAt: RefinementSettings.now, purpose: .refinement, destination: .claude,
          model: AppSettings.defaultRefinementModel, inputTokens: 120, outputTokens: 15,
          estimatedCost: UsageEvent.EstimatedCost(
            amount: Decimal(string: "0.000195")!, currencyCode: "USD",
            priceTableUpdatedOn: Self.priceTableDay),
          outcome: .succeeded)
      ])
    Self.expectNoText(events)
    // 予算の累計にも同じ額を記録している（統計とは別）
    #expect(
      try MonthlyUsageStore(database: database).entries().first?.amount
        == Decimal(string: "0.000195"))
  }

  @Test("AI-06, AI-08: 送って失敗したらローカルへの退避と失敗の種類を記録する")
  func recordsFallback() async throws {
    _ = try await refine(
      refinementPipeline(RefinementSettings.ready(), transport: CountingTransport(.status(401))))

    let events = usage.events
    #expect(events.map(\.outcome) == [.fellBack(.authenticationExpired)])
    #expect(events.first?.estimatedCost == nil)
  }

  @Test("AI-04, AI-08: 予算超過で送らなかったら、トークン数・推定費用なしで退避を記録する")
  func recordsBudgetExceeded() async throws {
    let transport = CountingTransport()
    _ = try await refine(
      refinementPipeline(
        RefinementSettings.ready(budgetLimit: Decimal(string: "0.000001")!), transport: transport))

    #expect(transport.count == 0)
    let events = usage.events
    #expect(events.map(\.outcome) == [.fellBack(.budgetExceeded)])
    #expect(events.first?.inputTokens == nil)
    #expect(events.first?.estimatedCost == nil)
  }

  @Test("AI-08: 送らずにローカルで整形したときは、送信を記録しない")
  func doesNotRecordLocalOnly() async throws {
    var settings = RefinementSettings.ready()
    settings.consentState = ConsentState()
    _ = try await refine(refinementPipeline(settings, transport: CountingTransport()))

    #expect(usage.events.isEmpty)
  }

  @Test("AI-05, AI-08: Sign in with ChatGPT は推定費用を記録せず、回数を記録する")
  func recordsChatGPTWithoutCost() async throws {
    var settings = RefinementSettings.ready()
    settings.cloudRefinementProvider = .chatGPTSignIn
    settings.chatGPTRefinementModel = "test-model"
    settings.consentState.grant(.transmission(.textRefinement(.chatGPT)))
    let chatGPT = PlanStreamingTransport()

    _ = try await refine(
      refinementPipeline(settings, transport: CountingTransport(), chatGPT: chatGPT))

    #expect(chatGPT.count == 1)
    let events = usage.events
    #expect(events.count == 1)
    #expect(events.first?.destination == .chatGPTSignIn)
    #expect(events.first?.model == "test-model")
    #expect(events.first?.estimatedCost == nil)
    #expect(events.first?.outcome == .succeeded)
  }

  // MARK: クラウド STT

  @Test("AI-08: クラウド STT を送ったら、音声の秒数・トークン数・推定費用を記録する")
  func recordsCloudSpeechRecognition() async throws {
    try store.save(CloudSpeechRecognitionSettings.ready())
    let transport = CountingStreamingTransport()
    let database = database
    let pipeline = CloudSpeechRecognitionPipeline(
      settingsStore: store, apiKeyStore: CloudSpeechRecognitionSettings.apiKeyStore(),
      database: { database },
      makeRecognizer: { parts in
        OpenAISpeechRecognizer(
          apiKey: parts.apiKey.value, configuration: parts.configuration, consent: parts.consent,
          sensitivity: parts.sensitivity, budget: parts.budget, transport: transport,
          didSend: parts.didSend)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
    guard
      case .ready(let recognizer) = await pipeline.prepareRecognizer(sensitivity: { Self.allowed })
    else {
      Issue.record("クラウド STT の認識器を作れなかった")
      return
    }
    let (audio, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
    // 1.5 秒の音声
    continuation.yield(
      AudioChunk(samples: Array(repeating: 0.25, count: 24_000), sampleRate: 16_000))
    continuation.finish()
    for await _ in recognizer.recognize(audio, session: SessionID()) {}

    let events = usage.events
    // 12 トークン × 1 USD + 5 トークン × 5 USD（100万トークンあたり）
    #expect(
      events == [
        UsageEvent(
          occurredAt: RefinementSettings.now, purpose: .cloudSpeechRecognition,
          destination: .openAIAPIKey, model: CloudSpeechRecognitionPipeline.model, inputTokens: 12,
          outputTokens: 5, audioSeconds: 1.5,
          estimatedCost: UsageEvent.EstimatedCost(
            amount: Decimal(string: "0.000037")!, currencyCode: "USD",
            priceTableUpdatedOn: Self.priceTableDay),
          outcome: .succeeded)
      ])
    Self.expectNoText(events)
  }

  // MARK: Edit

  @Test("AI-08: Edit を送ったら、用途を Edit としてトークン数・推定費用を記録する")
  func recordsEdit() async throws {
    try store.save(RefinementSettings.readyForEdit())
    let transport = CountingTransport()
    let database = database
    let pipeline = EditModeRequestPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(), database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(apiKeyStore: keys, configuration: configuration, transport: transport)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
    let session = try EditSession(selection: "明日の会議は9時からです。")
    var consent = ConsentState()
    consent.grant(.transmission(.editSelection(.claude)))
    let request = EditRequest(
      try session.cloudTransmission(to: .claude, consent: consent), instruction: "10時に直して")

    let result = try await pipeline.send(request, sensitivity: { Self.allowed })

    guard case .outcome(let outcome) = result else {
      Issue.record("Edit を送れなかった")
      return
    }
    #expect(outcome.proposedText != nil)
    let events = usage.events
    #expect(events.map(\.purpose) == [.edit])
    #expect(events.first?.outcome == .succeeded)
    #expect(events.first?.inputTokens == 120)
    #expect(events.first?.estimatedCost?.amount == Decimal(string: "0.000195"))
    Self.expectNoText(events)
  }

  // MARK: 送った後のキャンセル

  @Test("AI-08: 整形を送った後にキャンセルしたら、結果を返さずにキャンセルとして記録する", .timeLimit(.minutes(1)))
  func recordsCancelledRefinement() async throws {
    let transport = HangingTransport()
    try store.save(RefinementSettings.ready())
    let database = database
    let hanging = SessionRefinementPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(), database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(apiKeyStore: keys, configuration: configuration, transport: transport)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
    let task = Task {
      try await hanging.refine(
        Self.transcript, frontmostApp: "com.example.secretapp", sensitivity: { Self.safeInput })
    }
    #expect(await eventually { transport.count == 1 })

    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    let events = usage.events
    #expect(events.map(\.purpose) == [.refinement])
    #expect(events.first?.outcome == .cancelled)
    // 課金されたかもしれないため、予算に記録した見込みの推定費用を残す
    #expect((events.first?.estimatedCost?.amount ?? 0) > 0)
  }

  @Test("AI-08: Edit を送った後にキャンセルしたら、結果を返さずにキャンセルとして記録する", .timeLimit(.minutes(1)))
  func recordsCancelledEdit() async throws {
    try store.save(RefinementSettings.readyForEdit())
    let transport = HangingTransport()
    let database = database
    let pipeline = EditModeRequestPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(), database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(apiKeyStore: keys, configuration: configuration, transport: transport)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar, usage: usage)
    let editSession = try EditSession(selection: "明日の会議は9時からです。")
    var consent = ConsentState()
    consent.grant(.transmission(.editSelection(.claude)))
    let request = EditRequest(
      try editSession.cloudTransmission(to: .claude, consent: consent), instruction: "10時に直して")
    let task = Task {
      try await pipeline.send(request, sensitivity: { Self.allowed })
    }
    #expect(await eventually { transport.count == 1 })

    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(usage.events.map(\.purpose) == [.edit])
    #expect(usage.events.first?.outcome == .cancelled)
  }
}

/// 送られたリクエストを数え、キャンセルされるまで応答しない送信部。実ネットワークには出ない
final class HangingTransport: HTTPTransport {
  private let sent = Mutex(0)

  /// 送られたリクエストの数
  var count: Int { sent.withLock { $0 } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    sent.withLock { $0 += 1 }
    try await Task.sleep(for: .seconds(3600))
    throw CancellationError()
  }
}

/// 音声入力の終わりの統計（AI-08）。録音・認識・挿入・HUD は Stub に置き換える
@MainActor
struct DictationUsageStatisticsTests {
  let clock = ManualClock()
  let inserter = StubSessionInserter()
  let retention = StubAudioRetention()
  let hud: HUDController
  private let usage = StubUsageEventRecorder()
  /// ペットの育成に渡した文字数（PET-05）
  private final class GrowthInputs {
    var counts: [Int] = []
  }
  private let growth = GrowthInputs()
  nonisolated private static let wallClock = Date(timeIntervalSince1970: 1_800_000_000)

  init() {
    let clock = clock
    hud = HUDController(
      presenter: StubHUDPresenter(), scheduler: StubScheduler(), now: { clock.now })
  }

  private func makeCoordinator(
    recorder: StubAudioRecorder,
    steps: [StubSpeechRecognizer.Step] = [.confirmed("明日の会議")]
  ) -> SessionCoordinator {
    let clock = clock
    let session = SessionCoordinator(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: steps),
      refiner: StubSessionRefiner(),
      inserter: inserter,
      hud: hud,
      deadlineScheduler: StubScheduler(),
      audioRetention: retention,
      now: { clock.now },
      usage: usage,
      date: { Self.wallClock })
    session.onDictationInserted = { [growth] in growth.counts.append($0) }
    return session
  }

  @Test("AI-08, PET-05: 挿入を終えた音声入力ごとに、録音の時間と入れた文字数を本文なしで記録し、文字数だけを育成に渡す")
  func recordsDictation() async throws {
    let recorder = StubAudioRecorder()
    let session = makeCoordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    clock.advance(by: .milliseconds(2_500))
    session.toggle()
    #expect(await eventually { session.phase == .idle })
    #expect(await eventually { retention.events.contains(where: Self.isEnd) })

    let events = usage.events
    #expect(
      events == [
        UsageEvent(
          occurredAt: Self.wallClock, purpose: .dictation, outcome: .succeeded,
          recordingSeconds: 2.5, characterCount: 5)
      ])
    #expect(inserter.inserted.map(\.text) == ["明日の会議"])
    #expect(growth.counts == [5])
    #expect(!events.description.contains("会議"))
  }

  @Test("AI-08: 録音の時間は録音が実際に始まってから数え、マイクの使用許可などの待ち時間を含めない")
  func recordingSecondsExcludeStartWait() async throws {
    let microphone = GatedMicrophoneAccess()
    let recorder = StubAudioRecorder(microphone: microphone)
    let session = makeCoordinator(recorder: recorder)

    session.toggle()
    #expect(await eventually { microphone.isAsking })
    // 使用許可を待つ間の10秒は数えない
    clock.advance(by: .seconds(10))
    microphone.answer(true)
    #expect(await feedUntilReceived(recorder, retention: retention))
    clock.advance(by: .seconds(2))
    session.toggle()
    #expect(await eventually { session.phase == .idle })
    #expect(await eventually { retention.events.contains(where: Self.isEnd) })

    #expect(usage.events.map(\.recordingSeconds) == [2])
  }

  @Test("AI-08, AC-28: 挿入できずにプレビューへ退避した音声入力は記録しない")
  func doesNotRecordPreviewFallback() async throws {
    inserter.outcome = .preview(.plan(.targetChanged))
    let recorder = StubAudioRecorder()
    let session = makeCoordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.toggle()
    #expect(await eventually { session.phase == .idle })
    #expect(await eventually { retention.events.contains(where: Self.isEnd) })

    #expect(usage.events.isEmpty)
    #expect(growth.counts.isEmpty)
  }

  @Test("AI-08: 認識に失敗した音声入力は記録しない")
  func doesNotRecordFailedDictation() async throws {
    let recorder = StubAudioRecorder()
    let session = makeCoordinator(recorder: recorder, steps: [.fail(.engineFailed)])

    // 認識が失敗すると、録音を止めて失敗の表示へ進む
    session.toggle()
    #expect(await eventually { Self.isError(session.phase) })

    #expect(usage.events.isEmpty)
    #expect(growth.counts.isEmpty)
  }

  @Test("AI-08, AC-28: キャンセルした音声入力は記録しない")
  func doesNotRecordCancelledDictation() async throws {
    let recorder = StubAudioRecorder()
    let session = makeCoordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.cancel()
    #expect(session.phase == .idle)
    #expect(await eventually { retention.events.contains(where: Self.isEnd) })

    #expect(usage.events.isEmpty)
    #expect(growth.counts.isEmpty)
  }

  private static func isError(_ phase: SessionPhase) -> Bool {
    if case .error = phase { true } else { false }
  }

  private static func isEnd(_ event: StubAudioRetention.Event) -> Bool {
    if case .end = event { true } else { false }
  }
}

/// 設定画面の「統計を消す」（AI-08, AC-22）
@MainActor
struct UsageStatisticsSettingsTests {
  @Test("AI-08, AC-22: 「統計を消す」は統計だけを消し、今月の推定費用の累計（予算の判定）は残す")
  func removesStatisticsButKeepsMonthlyUsage() async throws {
    let suite = try TestDefaults()
    let database = try UtterDatabase.inMemory()
    let monthly = MonthlyUsageStore(database: database)
    let october = try UsageMonth(year: 2026, month: 10)
    try monthly.record(2, currencyCode: "USD", in: october)
    let statistics = UsageEventStore(database: database)
    try statistics.record(
      UsageEvent(occurredAt: RefinementSettings.now, purpose: .dictation, outcome: .succeeded),
      calendar: RefinementSettings.calendar)
    let recorder = UsageEventRecorder(
      isEnabled: { true }, database: { database }, calendar: RefinementSettings.calendar)
    let model = SettingsModel(
      store: AppSettingsStore(defaults: suite.defaults),
      openUsageStore: { MonthlyUsageStore(database: database) },
      removeUsageStatistics: { await recorder.removeAll() },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar)

    await model.removeAllUsageStatistics()

    #expect(model.usageStatisticsRemoval == .removed)
    #expect(try statistics.records(from: october, through: october).isEmpty)
    #expect(try monthly.spent(in: october, currencyCode: "USD") == 2)
    // 画面を開き直したら、前の結果を出し直さない
    model.reload()
    #expect(model.usageStatisticsRemoval == .idle)
  }

  @Test("AI-08: 「統計を記録する」は既定でオンで、オフを保存できる")
  func savesRecordingSetting() throws {
    let suite = try TestDefaults()
    let store = AppSettingsStore(defaults: suite.defaults)
    let database = try UtterDatabase.inMemory()
    let model = SettingsModel(
      store: store, openUsageStore: { MonthlyUsageStore(database: database) })
    #expect(model.form.usageStatisticsEnabled)

    model.form.usageStatisticsEnabled = false

    #expect(model.save())
    #expect(store.load().usageStatisticsEnabled == false)
  }
}
