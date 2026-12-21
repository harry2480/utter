import Foundation
import Synchronization
import Testing
import UtterCore

@testable import UtterAI

/// 同意・機密入力・予算・時間切れを確かめて届いた順に受け取る送信（#436）。送信先は Stub で、ネットワークに出ない
struct AIStreamingSenderTests {
  // swift-format-ignore: NeverUseForceTry
  private let yen = try! CostCurrency(code: "JPY")
  // swift-format-ignore: NeverUseForceTry
  private let october = try! YearMonth(year: 2026, month: 10)
  private let transmission = CloudTransmission.translation(.claude)
  private let request = AIMessagesRequest(
    system: "s", messages: [.init(role: .user, content: "質問")])

  private var granted: ConsentState {
    var consent = ConsentState()
    consent.grant(.transmission(transmission))
    return consent
  }

  /// 1トークン 1 円の単価表と、上限 100 円の予算を持つ BudgetGuard
  private func makeGuard() throws -> BudgetGuard {
    let estimator = CostEstimator(
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
        prices: [
          try ModelPrice(
            model: "m", inputPerMillionTokens: Decimal(1_000_000),
            outputPerMillionTokens: Decimal(1_000_000))
        ]))
    return BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(100), currency: yen), estimator: estimator,
      ledger: MonthlyUsageLedger(currency: yen))
  }

  /// 見込みは入力 10・出力 30 トークン（40 円）
  private func budget(_ budgetGuard: BudgetGuard, input: Int = 10, output: Int = 30)
    -> RefinementBudget
  {
    RefinementBudget(
      guard: budgetGuard, model: "m",
      expectedUsage: TokenUsage(inputTokens: input, outputTokens: output), month: october)
  }

  private func collect(_ stream: StoppableAsyncStream<AIStreamEvent>) async -> [AIStreamEvent] {
    var events: [AIStreamEvent] = []
    for await event in stream {
      events.append(event)
    }
    return events
  }

  private func timeouts(firstChunk: Duration, total: Duration) throws -> AIStreamingSender.Timeouts
  {
    try AIStreamingSender.Timeouts(firstChunk: firstChunk, total: total)
  }

  @Test("TRN-03, ASK-05: 断片を届いた順に流し、最後まで届けば届いた使用量で予算を確定する")
  func streamsAndSettlesWithActualUsage() async throws {
    let budgetGuard = try makeGuard()
    let usage = TokenUsage(inputTokens: 12, outputTokens: 8)
    let stub = StubAIStreamingProvider.chunks(["お", "はよう"], usage: usage)
    let capture = CloudSendCapture()

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }, didSend: capture.capture))

    #expect(events == [.text("お"), .text("はよう"), .finished(usage)])
    #expect(stub.receivedRequests == [request])
    #expect(await budgetGuard.ledger.spent(in: october) == 20)
    let report = try #require(capture.report)
    #expect(report.usage == usage)
    #expect(report.failure == nil)
    #expect(report.recordedCost?.cost.amount == 20)
    #expect(!report.isCallerCancelled)
  }

  @Test(
    "AC-06, TRN-07, ASK-06: 翻訳・質問の同意がなければ送らない（ほかの同意がそろっていても）",
    arguments: [CloudTransmission.translation(.claude), .ask(.claude)])
  func needsConsent(_ transmission: CloudTransmission) async throws {
    var allButTarget = ConsentState()
    for scope in ConsentScope.allCases where scope != .transmission(transmission) {
      allButTarget.grant(scope)
    }
    for consent in [ConsentState(), .refinementGranted(), allButTarget] {
      let budgetGuard = try makeGuard()
      let stub = StubAIStreamingProvider.chunks(["a"])
      let capture = CloudSendCapture()

      let events = await collect(
        AIStreamingSender(provider: stub).send(
          request, as: transmission, consent: { consent }, budget: budget(budgetGuard),
          sensitivity: { .allowedInput }, didSend: capture.capture))

      #expect(events == [.failed(.consentNotGranted)])
      #expect(stub.callCount == 0)
      #expect(capture.report == nil)
      #expect(try await budgetGuard.estimatedCostSummary(in: october).estimatedSpent == 0)
    }
  }

  @Test("TRN-03, ASK-05: 読む Task を取り消したら、溜まっている断片も返さずに終わる")
  func cancellationDropsBufferedEvents() async throws {
    let stub = StubAIStreamingProvider(
      steps: [.event(.text("a")), .event(.text("b")), .event(.text("c")), .hang])
    let stream = AIStreamingSender(provider: stub).send(
      request, as: transmission, consent: { [granted] in granted }, budget: nil,
      sensitivity: { .allowedInput })
    let reader = Task {
      var received: [AIStreamEvent] = []
      for await event in stream {
        received.append(event)
        if event == .text("a") {
          // b・c が溜まるのを待ってから取り消す
          try? await Task.sleep(for: .milliseconds(100))
          withUnsafeCurrentTask { $0?.cancel() }
        }
      }
      return received
    }
    #expect(await reader.value == [.text("a")])
    try await waitUntil { stub.stoppedCount == 1 }
  }

  @Test("TRN-03, ASK-05: 取り消さなければ、溜まった要素をすべて返す")
  func stoppableStreamKeepsBuffered() async {
    let (base, continuation) = AsyncStream.makeStream(of: Int.self)
    for value in 1...3 { continuation.yield(value) }
    continuation.finish()
    var received: [Int] = []
    for await value in StoppableAsyncStream(base) { received.append(value) }
    #expect(received == [1, 2, 3])
  }

  @Test("7章: パスワード欄・機密アプリでは送らない")
  func suppressesSensitiveInput() async throws {
    let stub = StubAIStreamingProvider.chunks(["a"])

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted }, budget: nil,
        sensitivity: { .secureFieldInput }))

    #expect(events == [.failed(.sensitiveInputSuppressed)])
    #expect(stub.callCount == 0)
  }

  @Test("AC-06: 送信の種類の送信先と送信先の口が違えば送らない")
  func rejectsDestinationMismatch() async throws {
    let stub = StubAIStreamingProvider.chunks(["a"])
    var consent = ConsentState()
    for scope in ConsentScope.allCases { consent.grant(scope) }

    for other in [CloudTransmission.compose(.chatGPT), .speechRecognition] {
      let events = await collect(
        AIStreamingSender(provider: stub).send(
          request, as: other, consent: { [consent] in consent }, budget: nil,
          sensitivity: { .allowedInput }))
      #expect(events == [.failed(.destinationMismatch)])
    }
    #expect(stub.callCount == 0)
  }

  @Test("TRN-19, AC-06: ページを読ませる道具は翻訳の送信にだけ渡し、ほかの用途では送らない")
  func rejectsWebFetchOutsideTranslation() async throws {
    let stub = StubAIStreamingProvider.chunks(["a"])
    var consent = ConsentState()
    for scope in ConsentScope.allCases { consent.grant(scope) }
    let page = AIMessagesRequest(
      system: "s", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 10))

    for other in [
      CloudTransmission.ask(.claude), .editSelection(.claude), .textRefinement(.claude),
    ] {
      let events = await collect(
        AIStreamingSender(provider: stub).send(
          page, as: other, consent: { [consent] in consent }, budget: nil,
          sensitivity: { .allowedInput }))
      #expect(events == [.failed(.destinationMismatch)])
    }
    #expect(stub.callCount == 0)
  }

  @Test("AC-06: 予約を待った後の送る直前に同意を撤回していたら送らず、予約を取り消す")
  func rechecksConsentBeforeSending() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.chunks(["a"])
    let calls = Mutex(0)
    let granted = granted

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission,
        consent: {
          let count = calls.withLock { count in
            count += 1
            return count
          }
          return count == 1 ? granted : ConsentState()
        },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }))

    #expect(events == [.failed(.consentNotGranted)])
    #expect(stub.callCount == 0)
    #expect(calls.withLock { $0 } == 2)
    let summary = try await budgetGuard.estimatedCostSummary(in: october)
    #expect(summary.estimatedSpent == 0)
    #expect(summary.reserved == 0)
  }

  @Test("AI-04: 予算の上限を超える見込みなら送らない")
  func respectsBudget() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.chunks(["a"])

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard, input: 100, output: 1), sensitivity: { .allowedInput }))

    #expect(events == [.failed(.provider(.budgetExceeded))])
    #expect(stub.callCount == 0)
  }

  @Test(
    "AI-05: 打ち切り・拒否は、それまでの断片を流したうえで失敗を返し、届いた使用量で確定する",
    arguments: [AIStreamFailure.truncated, .refused])
  func settlesIncompleteWithUsage(_ failure: AIStreamFailure) async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(
      after: ["途中"], with: failure, usage: TokenUsage(inputTokens: 10, outputTokens: 50))
    let capture = CloudSendCapture()

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }, didSend: capture.capture))

    #expect(
      events == [
        .text("途中"), .usage(TokenUsage(inputTokens: 10, outputTokens: 50)), .failed(failure),
      ])
    #expect(await budgetGuard.ledger.spent(in: october) == 60)
    #expect(capture.report?.failure == .invalidResponse)
  }

  @Test("AI-05: 課金されない失敗は予約を取り消す")
  func cancelsReservationForUnbilledFailure() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(after: [], with: .provider(.quotaExceeded))

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }))

    #expect(events == [.failed(.provider(.quotaExceeded))])
    let summary = try await budgetGuard.estimatedCostSummary(in: october)
    #expect(summary.estimatedSpent == 0)
    #expect(summary.reserved == 0)
  }

  @Test("AI-05: 途中の失敗は、入力は届いた使用量、出力は見込み以上で確定する（少なめに数えない）")
  func settlesMidStreamFailureConservatively() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(
      after: ["途中"], with: .provider(.networkUnavailable),
      usage: TokenUsage(inputTokens: 12, outputTokens: 1))

    let events = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }))

    #expect(events.last == .failed(.provider(.networkUnavailable)))
    // 入力 12 + 出力は見込みの 30
    #expect(await budgetGuard.ledger.spent(in: october) == 42)
  }

  @Test("AI-04: 失敗しても送り直さない")
  func doesNotRetry() async throws {
    let stub = StubAIStreamingProvider.failing(after: [], with: .provider(.networkUnavailable))

    _ = await collect(
      AIStreamingSender(provider: stub).send(
        request, as: transmission, consent: { [granted] in granted }, budget: nil,
        sensitivity: { .allowedInput }))

    #expect(stub.callCount == 1)
  }

  @Test("AI-06, TRN-03, ASK-05: 最初の断片が時間内に届かなければ、通信を止めて時間切れを返し、見込み費用で確定する")
  func timesOutBeforeFirstChunk() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider(steps: [.hang])
    let capture = CloudSendCapture()

    let events = await collect(
      AIStreamingSender(
        provider: stub, timeouts: try timeouts(firstChunk: .milliseconds(50), total: .seconds(30))
      ).send(
        request, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard), sensitivity: { .allowedInput }, didSend: capture.capture))

    #expect(events == [.failed(.provider(.timeout))])
    #expect(await budgetGuard.ledger.spent(in: october) == 40)
    #expect(capture.report?.failure == .timeout)
    try await waitUntil { stub.stoppedCount == 1 }
  }

  @Test("AI-06, TRN-03, ASK-05: 最初の断片が届いても、全体の時間を過ぎたら時間切れを返す")
  func timesOutInTotal() async throws {
    let stub = StubAIStreamingProvider(steps: [.event(.text("a")), .hang])

    let events = await collect(
      AIStreamingSender(
        provider: stub,
        timeouts: try timeouts(firstChunk: .milliseconds(50), total: .milliseconds(200))
      ).send(
        request, as: transmission, consent: { [granted] in granted }, budget: nil,
        sensitivity: { .allowedInput }))

    #expect(events == [.text("a"), .failed(.provider(.timeout))])
    try await waitUntil { stub.stoppedCount == 1 }
  }

  @Test("AI-06: 時間切れの上限は正で、最初の断片までは全体以下")
  func validatesTimeouts() {
    #expect(throws: AIStreamingSenderError.nonPositiveTimeout) {
      try AIStreamingSender.Timeouts(firstChunk: .zero, total: .seconds(1))
    }
    #expect(throws: AIStreamingSenderError.nonPositiveTimeout) {
      try AIStreamingSender.Timeouts(firstChunk: .seconds(1), total: .zero)
    }
    #expect(throws: AIStreamingSenderError.firstChunkLongerThanTotal) {
      try AIStreamingSender.Timeouts(firstChunk: .seconds(2), total: .seconds(1))
    }
    #expect(
      AIStreamingSender.Timeouts.default.firstChunk <= AIStreamingSender.Timeouts.default.total)
  }

  @Test("AI-05, ASK-05: 読む側が止めたら通信を止め、その後は何も流さず、予算は届いた使用量で1回だけ確定する")
  func stopsWhenReaderStops() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider(
      steps: [
        .event(.usage(TokenUsage(inputTokens: 12, outputTokens: 1))), .event(.text("a")), .hang,
      ])
    let (reports, reported) = AsyncStream.makeStream(of: CloudSendReport.self)

    var received: [AIStreamEvent] = []
    for await event in AIStreamingSender(provider: stub).send(
      request, as: transmission, consent: { [granted] in granted },
      budget: budget(budgetGuard), sensitivity: { .allowedInput },
      didSend: { reported.yield($0) })
    {
      received.append(event)
      if event == .text("a") { break }
    }

    var iterator = reports.makeAsyncIterator()
    let report = try #require(await iterator.next())
    #expect(report.isCallerCancelled)
    #expect(report.failure == .cancelled)
    #expect(received == [.usage(TokenUsage(inputTokens: 12, outputTokens: 1)), .text("a")])
    // 届いた使用量（入力 12 + 出力 1）で確定する（ASK-05）
    #expect(await budgetGuard.ledger.spent(in: october) == 13)
    #expect(try await budgetGuard.estimatedCostSummary(in: october).reserved == 0)
    try await waitUntil { stub.stoppedCount == 1 }
  }

  @Test("TRN-19, AI-05: ページを読ませる送信が途中で失敗したら、入力も見込み以上で確定する（読んだ本文の分を少なめに数えない）")
  func pageReadingFailureSettlesExpectedInput() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(
      after: ["途中"], with: .provider(.networkUnavailable),
      usage: TokenUsage(inputTokens: 12, outputTokens: 1))
    let page = AIMessagesRequest(
      system: "s", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 10))

    _ = await collect(
      AIStreamingSender(provider: stub).send(
        page, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard, input: 50), sensitivity: { .allowedInput }))

    // 入力は見込みの 50、出力は見込みの 30
    #expect(await budgetGuard.ledger.spent(in: october) == 80)
  }

  @Test("TRN-19, AI-05: ページを読ませる送信を止めたら、入力は見込み以上、出力は届いた使用量で確定する")
  func pageReadingStopSettlesExpectedInput() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider(
      steps: [
        .event(.usage(TokenUsage(inputTokens: 12, outputTokens: 1))), .event(.text("a")), .hang,
      ])
    let page = AIMessagesRequest(
      system: "s", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 10))
    let (reports, reported) = AsyncStream.makeStream(of: CloudSendReport.self)

    for await event in AIStreamingSender(provider: stub).send(
      page, as: transmission, consent: { [granted] in granted },
      budget: budget(budgetGuard, input: 50), sensitivity: { .allowedInput },
      didSend: { reported.yield($0) })
    where event == .text("a") {
      break
    }

    var iterator = reports.makeAsyncIterator()
    _ = try #require(await iterator.next())
    #expect(await budgetGuard.ledger.spent(in: october) == 51)
  }

  @Test("TRN-19, AI-05: 見込みが小さくても、途中で終わったページの送信は読める本文の上限と読み直しの分を入力に足して確定する")
  func pageReadingFailureAddsContentLimit() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(
      after: ["途中"], with: .provider(.networkUnavailable),
      usage: TokenUsage(inputTokens: 12, outputTokens: 1))
    let page = AIMessagesRequest(
      system: "s", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 10))

    _ = await collect(
      AIStreamingSender(provider: stub).send(
        page, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard, input: 5), sensitivity: { .allowedInput }))

    // 入力は届いた 12 の2回分（ページを読んだ後の読み直し）+ 読める本文の上限 10、出力は見込みの 30
    #expect(await budgetGuard.ledger.spent(in: october) == 64)
  }

  @Test("TRN-19, AI-05: 読む本文の上限に負の値を渡したら 0 にする（少なめに数えない）")
  func webFetchClampsNegativeLimit() {
    #expect(AIWebFetch(maxContentTokens: -20).maxContentTokens == 0)
    #expect(AIWebFetch(maxContentTokens: 10).maxContentTokens == 10)
  }

  @Test("TRN-19, AI-05: ページを読めなかった応答は、生成を終えて知らせた使用量で確定する")
  func pageUnavailableSettlesReportedUsage() async throws {
    let budgetGuard = try makeGuard()
    let stub = StubAIStreamingProvider.failing(
      after: [], with: .pageUnavailable(.notAccessible),
      usage: TokenUsage(inputTokens: 12, outputTokens: 1))
    let page = AIMessagesRequest(
      system: "s", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 10))

    _ = await collect(
      AIStreamingSender(provider: stub).send(
        page, as: transmission, consent: { [granted] in granted },
        budget: budget(budgetGuard, input: 50), sensitivity: { .allowedInput }))

    #expect(await budgetGuard.ledger.spent(in: october) == 13)
  }

  @Test("TRN-19: ページを読ませる送信は、最初の断片まで・全体ともに長く待つ（全文訳は長い）")
  func pageReadingTimeouts() throws {
    let page = AIStreamingSender.Timeouts.default.forPageReading
    #expect(page.firstChunk == AIStreamingSender.Timeouts.pageReadingFirstChunk)
    #expect(page.total == AIStreamingSender.Timeouts.pageReadingTotal)
    let short = try timeouts(firstChunk: .seconds(1), total: .seconds(5)).forPageReading
    #expect(short.firstChunk == AIStreamingSender.Timeouts.pageReadingFirstChunk)
    #expect(short.total == AIStreamingSender.Timeouts.pageReadingTotal)
    let long = try timeouts(firstChunk: .seconds(1), total: .seconds(900)).forPageReading
    #expect(long.total == .seconds(900))
  }

  /// 条件が成り立つまで待つ（最大 2 秒）
  private func waitUntil(_ condition: @Sendable () -> Bool) async throws {
    for _ in 0..<200 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("条件が成り立たなかった")
  }
}
