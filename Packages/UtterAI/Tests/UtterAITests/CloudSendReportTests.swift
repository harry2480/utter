import Foundation
import Synchronization
import Testing
import UtterCore
import UtterSpeech

@testable import UtterAI

/// 統計の記録のための送信の報告（AI-08）と、統計の1件への変換
struct CloudSendReportTests {
  private let yen = try! CostCurrency(code: "JPY")
  private let october = try! YearMonth(year: 2026, month: 10)
  private let request = RefinementRequest(
    text: "えーと明日の会議は10時からです", mode: .natural, style: .polite)
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  /// 1トークン 1 円の単価表（モデル m、更新日 2026-10-01）
  private func priceTable() throws -> PriceTable {
    try PriceTable(
      currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
      prices: [
        try ModelPrice(
          model: "m", inputPerMillionTokens: Decimal(1_000_000),
          outputPerMillionTokens: Decimal(1_000_000))
      ])
  }

  /// 上限 `limit` 円の予算
  private func makeGuard(limit: Int = 100) throws -> BudgetGuard {
    BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(limit), currency: yen),
      estimator: CostEstimator(priceTable: try priceTable()),
      ledger: MonthlyUsageLedger(currency: yen))
  }

  private func budget(_ budgetGuard: BudgetGuard, expected tokens: Int = 30) -> RefinementBudget {
    RefinementBudget(
      guard: budgetGuard, model: "m",
      expectedUsage: TokenUsage(inputTokens: tokens, outputTokens: 0), month: october)
  }

  private func recorded(_ amount: Int) -> RecordedEstimatedCost {
    RecordedEstimatedCost(
      cost: EstimatedCost(amount: Decimal(amount), currency: yen), month: october)
  }

  // MARK: - ルーターの報告

  @Test("AI-08: 整形の応答を受けたら、トークン数と予算に記録した推定費用を報告する")
  func refinementReportsUsageAndCost() async throws {
    let usage = TokenUsage(inputTokens: 12, outputTokens: 8)
    let stub = StubAIProvider(behavior: .respond("明日の会議は10時からです。", usage: usage))
    let router = try RefinementRouter(provider: stub)
    let sent = CloudSendCapture()

    _ = try await router.refine(
      request, consent: { .refinementGranted() }, budget: budget(try makeGuard()),
      sensitivity: { .allowedInput }, didSend: { sent.capture($0) })

    #expect(
      sent.report == CloudSendReport(usage: usage, failure: nil, recordedCost: recorded(20)))
  }

  @Test("AI-08: 送信が失敗したら失敗の種類を報告し、予算超過で送らなかったときは報告しない")
  func refinementReportsFailureOnlyWhenSent() async throws {
    let failing = try RefinementRouter(provider: StubAIProvider(behavior: .fail(.quotaExceeded)))
    let failed = CloudSendCapture()
    _ = try await failing.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput },
      didSend: { failed.capture($0) })
    #expect(
      failed.report == CloudSendReport(usage: nil, failure: .quotaExceeded, recordedCost: nil))

    let router = try RefinementRouter(provider: StubAIProvider(behavior: .echo))
    let notSent = CloudSendCapture()
    let outcome = try await router.refine(
      request, consent: { .refinementGranted() },
      budget: budget(try makeGuard(limit: 10), expected: 30), sensitivity: { .allowedInput },
      didSend: { notSent.capture($0) })
    #expect(outcome.fallbackReason == .providerFailed(.budgetExceeded))
    #expect(notSent.report == nil)
  }

  @Test(
    "AI-08: 送信中に呼び出し元がキャンセルしても、結果は返さずに報告は届く", .timeLimit(.minutes(1)))
  func refinementReportsEvenWhenCancelled() async throws {
    let stub = StubAIProvider(behavior: .echo, delay: .seconds(60))
    let router = try RefinementRouter(provider: stub)
    let sent = CloudSendCapture()
    let request = request
    let refinementBudget = budget(try makeGuard(), expected: 30)
    let task = Task {
      try await router.refine(
        request, consent: { .refinementGranted() }, budget: refinementBudget,
        sensitivity: { .allowedInput }, didSend: { sent.capture($0) })
    }
    while await stub.callCount == 0 {
      await Task.yield()
    }

    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    // 課金されたかもしれないため、見込み費用で記録した額を報告する
    #expect(
      sent.report
        == CloudSendReport(
          usage: nil, failure: .cancelled, recordedCost: recorded(30), isCallerCancelled: true))
  }

  @Test("AI-08: Edit の応答を受けたら、トークン数と推定費用を報告する")
  func editReportsUsageAndCost() async throws {
    let usage = TokenUsage(inputTokens: 5, outputTokens: 5)
    let router = try EditRouter(
      provider: StubAIProvider(behavior: .respond("明日の会議は10時から始まります。", usage: usage)))
    let sent = CloudSendCapture()

    let outcome = try await router.edit(
      try EditRequest.make(), consent: { .editSelectionGranted() }, budget: budget(try makeGuard()),
      sensitivity: { .allowedInput }, didSend: { sent.capture($0) })

    #expect(outcome.proposedText != nil)
    #expect(sent.report == CloudSendReport(usage: usage, failure: nil, recordedCost: recorded(10)))
  }

  @Test("AI-08: クラウド STT は送った音声の長さとトークン数・推定費用を報告する")
  func speechRecognitionReportsAudioDuration() async throws {
    let transport = OpenAIProviderTests.StubTransport(
      .response(status: 200, body: OpenAISpeechRecognizerTests.successBody))
    let reports = Mutex<[CloudSendReport]>([])
    let october = october
    let recognizer = OpenAISpeechRecognizer(
      apiKey: "sk-test-secret", configuration: try OpenAISpeechRecognizer.Configuration(model: "m"),
      consent: { OpenAISpeechRecognizerTests.speechGranted }, sensitivity: { .allowedInput },
      budget: SpeechRecognitionBudget(
        guard: try makeGuard(), expectedUsagePerSecond: TokenUsage(inputTokens: 3, outputTokens: 1),
        currentMonth: { october }),
      transport: transport, didSend: { report in reports.withLock { $0.append(report) } })
    // 16 Hz で 1 秒の音声を 2 つ
    let second = AudioChunk(samples: Array(repeating: 0.25, count: 16), sampleRate: 16)
    let (audio, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
    continuation.yield(second)
    continuation.yield(second)
    continuation.finish()

    for await _ in recognizer.recognize(audio, session: SessionID()) {}

    #expect(
      reports.withLock { $0 } == [
        CloudSendReport(
          usage: TokenUsage(inputTokens: 12, outputTokens: 5), failure: nil,
          recordedCost: recorded(17), audioDuration: .seconds(2))
      ])
  }

  // MARK: - 統計の1件への変換

  @Test("AI-08: 予算に記録した推定費用があればそれを、単価表の更新日とともに残す")
  func eventUsesRecordedCost() throws {
    let report = CloudSendReport(
      usage: TokenUsage(inputTokens: 12, outputTokens: 8), failure: nil, recordedCost: recorded(25))

    let event = UsageEvent.cloudSend(
      purpose: .refinement, destination: .claude, model: "m", at: date, report: report,
      outcome: .succeeded, priceTable: try priceTable())

    #expect(
      event
        == UsageEvent(
          occurredAt: date, purpose: .refinement, destination: .claude, model: "m",
          inputTokens: 12, outputTokens: 8,
          estimatedCost: UsageEvent.EstimatedCost(
            amount: 25, currencyCode: "JPY",
            priceTableUpdatedOn: UsageDate(year: 2026, month: 10, day: 1)!),
          outcome: .succeeded))
  }

  @Test("AI-04, AI-08: 予算がなくても単価表があれば、応答のトークン数から推定費用を計算する")
  func eventEstimatesWithoutBudget() throws {
    let report = CloudSendReport(
      usage: TokenUsage(inputTokens: 3, outputTokens: 4), failure: nil, recordedCost: nil)

    let event = UsageEvent.cloudSend(
      purpose: .refinement, destination: .claude, model: "m", at: date, report: report,
      outcome: .succeeded, priceTable: try priceTable())

    #expect(event.estimatedCost?.amount == 7)
    #expect(event.estimatedCost?.currencyCode == "JPY")
  }

  @Test(
    "AI-08: 単価表がない・単価表にモデルがない・トークン課金でない送信先は、トークン数だけを残す")
  func eventWithoutCost() throws {
    let usage = TokenUsage(inputTokens: 3, outputTokens: 4)
    let report = CloudSendReport(usage: usage, failure: nil, recordedCost: nil)

    let withoutTable = UsageEvent.cloudSend(
      purpose: .refinement, destination: .chatGPTSignIn, model: "m", at: date, report: report,
      outcome: .succeeded, priceTable: nil)
    let unknownModel = UsageEvent.cloudSend(
      purpose: .refinement, destination: .claude, model: "unknown", at: date, report: report,
      outcome: .succeeded, priceTable: try priceTable())
    let notSent = UsageEvent.cloudSend(
      purpose: .refinement, destination: .claude, model: "m", at: date, report: nil,
      outcome: .fellBack(.budgetExceeded), priceTable: try priceTable())

    #expect(withoutTable.estimatedCost == nil)
    #expect(withoutTable.inputTokens == 3)
    #expect(withoutTable.outputTokens == 4)
    #expect(unknownModel.estimatedCost == nil)
    #expect(notSent.estimatedCost == nil)
    #expect(notSent.inputTokens == nil)
  }

  @Test(
    "AI-05: 課金されない失敗の分け方は、予算の予約と統計で同じ",
    arguments: [
      AIProviderError.timeout, .authenticationExpired, .quotaExceeded, .budgetExceeded,
      .budgetUnverifiable, .networkUnavailable, .invalidResponse, .cancelled,
    ])
  func unbilledFailuresMatch(_ error: AIProviderError) {
    #expect(UsageEvent.Failure(error).isUnbilled == error.isUnbilled)
  }

  @Test("AI-06, AI-08: 送信の失敗と退避の理由を統計の区分にする")
  func mapsFailures() {
    #expect(UsageEvent.Failure(AIProviderError.cancelled) == .providerCancelled)
    #expect(UsageEvent.Failure(AIProviderError.budgetExceeded) == .budgetExceeded)
    #expect(UsageEvent.Failure(AIProviderError.budgetUnverifiable) == .budgetUnverifiable)
    #expect(UsageEvent.Failure(RefinementFallbackReason.providerFailed(.timeout)) == .timeout)
    #expect(
      UsageEvent.Failure(RefinementFallbackReason.validationFailed(.empty)) == .validationFailed)
    #expect(UsageEvent.Failure(RefinementFallbackReason.consentNotGranted) == nil)
    #expect(UsageEvent.Failure(EditFailureReason.sensitiveInputSuppressed) == nil)
    #expect(
      UsageEvent.Failure(EditFailureReason.providerFailed(.networkUnavailable))
        == .networkUnavailable)

    let ok = CloudSendReport(usage: nil, failure: nil, recordedCost: nil)
    let cancelled = CloudSendReport(
      usage: nil, failure: .cancelled, recordedCost: nil, isCallerCancelled: true)
    // 呼び出し元が取り消していない送信部のキャンセル（`URLError(.cancelled)` など）は、利用者の取消にしない
    let providerCancelled = CloudSendReport(usage: nil, failure: .cancelled, recordedCost: nil)
    let timeout = CloudSendReport(usage: nil, failure: .timeout, recordedCost: nil)
    #expect(UsageEvent.sendOutcome(ok) == .succeeded)
    #expect(UsageEvent.sendOutcome(cancelled) == .cancelled)
    #expect(UsageEvent.sendOutcome(providerCancelled) == .failed(.providerCancelled))
    #expect(UsageEvent.sendOutcome(timeout) == .failed(.timeout))
  }
}
