import Foundation
import Testing
import UtterAI
import UtterCore
import UtterEvaluation

@testable import CloudRefinementEval

@Suite("整形の実行（Stub のプロバイダー）")
struct EvalRunnerTests {
  private static let options = EvalOptions(
    source: .file("set.json"), output: "/tmp/out.json", model: "model-x",
    inputPricePerMillionTokens: 1, outputPricePerMillionTokens: 5, maxCost: 1, maxRequests: 10,
    maxOutputTokens: 100)

  private func runner(_ provider: any AIProvider, limit: Decimal = 1) throws -> EvalRunner {
    let plan = try EvalPlan(samples: [], dictionaryTerms: [], options: Self.options)
    return try EvalRunner(
      provider: provider,
      budgetGuard: BudgetGuard(
        budget: try MonthlyBudget(limitAmount: limit, currency: plan.priceTable.currency),
        estimator: CostEstimator(priceTable: plan.priceTable),
        ledger: MonthlyUsageLedger(currency: plan.priceTable.currency)),
      model: "model-x", month: try YearMonth(year: 2026, month: 12), timeout: .seconds(5))
  }

  private func plan(_ samples: [EvaluationSample] = sampleSet) throws -> EvalPlan {
    try EvalPlan(samples: samples, dictionaryTerms: [], options: Self.options)
  }

  @Test("検証を通った応答は、仕上げ（紛れのないフィラーの除去・前後の空白の除去）の後の結果を refinedOutput に書く")
  func refined() async throws {
    let provider = StubAIProvider(
      behavior: .respond(
        "  えーと明日の会議は延期です。\n", usage: TokenUsage(inputTokens: 200, outputTokens: 30)))
    let records = try await runner(provider).run(try plan([sampleSet[0]]))

    #expect(records.count == 1)
    #expect(records[0].status == .refined)
    #expect(records[0].sample.refinedOutput == "明日の会議は延期です。")
    #expect(records[0].usage == TokenUsage(inputTokens: 200, outputTokens: 30))
    #expect(records[0].recordedCost?.amount == Decimal(200) / 1_000_000 + Decimal(150) / 1_000_000)
    // 送った入力は計画どおり（アプリと同じ RefinementRequest）
    let expected = try #require(try plan([sampleSet[0]]).items[0].request)
    #expect(await provider.receivedRequests == [expected])
  }

  @Test("検証で弾かれた応答は refinedOutput を書かず、失敗の項目を記録する。次の発話は送る")
  func validationFailed() async throws {
    let provider = StubAIProvider(
      behavior: .respond("", usage: TokenUsage(inputTokens: 100, outputTokens: 0)))
    let records = try await runner(provider).run(try plan())

    #expect(records.map(\.status) == Array(repeating: .validationFailed(.empty), count: 3))
    #expect(records.allSatisfy { $0.sample.refinedOutput == nil })
    #expect(records.allSatisfy { $0.usage != nil })
    #expect(await provider.callCount == 3)
  }

  @Test("送った後に中断されたら、送った失敗として推定費用ごと記録し、残りは送らない")
  func cancelledAfterSend() async throws {
    let provider = StubAIProvider(
      behavior: .respond("明日の会議は延期です。", usage: TokenUsage(inputTokens: 200, outputTokens: 30)))
    await provider.holdResponses()
    let runner = try runner(provider)
    let plan = try plan()
    let task = Task { await runner.run(plan) }
    while await provider.callCount == 0 {
      try await Task.sleep(for: .milliseconds(10))
    }
    task.cancel()
    let records = await task.value
    await provider.releaseResponses()

    #expect(
      records.map(\.status) == [
        .providerFailed(.cancelled), .notSent(.stoppedAfterFailure), .notSent(.stoppedAfterFailure),
      ])
    #expect(records[0].recordedCost != nil)
    #expect(await provider.callCount == 1)
  }

  @Test("通信の失敗は送った失敗として記録し、次の発話は送る")
  func providerFailed() async throws {
    let provider = StubAIProvider(behavior: .fail(.networkUnavailable))
    let records = try await runner(provider).run(try plan())

    #expect(
      records.map(\.status) == Array(repeating: .providerFailed(.networkUnavailable), count: 3))
    #expect(records.allSatisfy { $0.sample.refinedOutput == nil })
    #expect(await provider.callCount == 3)
  }

  @Test(
    "認証の失敗・利用枠の不足のあとは、残りを送らない", arguments: [AIProviderError.authenticationExpired, .quotaExceeded])
  func stopsAfterFailure(_ error: AIProviderError) async throws {
    let provider = StubAIProvider(behavior: .fail(error))
    let records = try await runner(provider).run(try plan())

    #expect(
      records.map(\.status) == [
        .providerFailed(error), .notSent(.stoppedAfterFailure), .notSent(.stoppedAfterFailure),
      ])
    #expect(await provider.callCount == 1)
  }

  @Test("費用の上限に達する発話は送らず、残りも送らない")
  func budgetExceeded() async throws {
    let provider = StubAIProvider(behavior: .echo)
    let records = try await runner(provider, limit: Decimal(string: "0.0000001")!).run(try plan())

    #expect(
      records.map(\.status) == [
        .notSent(.budgetExceeded), .notSent(.stoppedAfterFailure), .notSent(.stoppedAfterFailure),
      ])
    #expect(await provider.callCount == 0)
  }

  @Test("送らない発話（sttOutput がない）は送らずに記録する")
  func skipped() async throws {
    var options = Self.options
    options.text = .sttOutput
    let plan = try EvalPlan(samples: sampleSet, dictionaryTerms: [], options: options)
    let provider = StubAIProvider(behavior: .echo)
    let records = try await runner(provider).run(plan)

    #expect(records.map(\.status) == Array(repeating: .notSent(.noSTTOutput), count: 3))
    #expect(await provider.callCount == 0)
  }

  @Test(
    "送ったが失敗した件が3件続いたら、残りを送らない",
    arguments: [AIProviderError.timeout, .networkUnavailable, .invalidResponse])
  func stopsAfterConsecutiveFailures(_ error: AIProviderError) async throws {
    let provider = StubAIProvider(behavior: .fail(error))
    let records = try await runner(provider).run(try plan(fiveSamples))

    #expect(
      records.map(\.status) == [
        .providerFailed(error), .providerFailed(error), .providerFailed(error),
        .notSent(.stoppedAfterFailure), .notSent(.stoppedAfterFailure),
      ])
    #expect(await provider.callCount == EvalRunner.maxConsecutiveFailures)
  }

  @Test("応答を受け取れた発話があれば、続いた失敗の数を数え直す")
  func resetsConsecutiveFailures() async throws {
    let provider = SequenceProvider([
      .failure(.timeout), .failure(.timeout), .success(nil),
      .failure(.timeout), .failure(.timeout),
    ])
    let records = try await runner(provider).run(try plan(fiveSamples))

    #expect(
      records.map(\.status.name) == [
        "providerFailed", "providerFailed", "refined", "providerFailed", "providerFailed",
      ])
    #expect(await provider.callCount == 5)
  }

  @Test("区分名と理由")
  func statusNames() {
    #expect(EvalStatus.refined.name == "refined")
    #expect(EvalStatus.refined.reason == nil)
    #expect(EvalStatus.validationFailed(.lengthRatioOutOfRange).reason == "lengthRatioOutOfRange")
    #expect(EvalStatus.providerFailed(.timeout).name == "providerFailed")
    #expect(EvalStatus.providerFailed(.timeout).reason == "timeout")
    #expect(EvalStatus.notSent(.budgetExceeded).reason == "budgetExceeded")
    // 推定できずに送らなかった件は「送ったが失敗した」に数えず、残りの発話も止める
    #expect(EvalStatus(.providerFailed(.budgetUnverifiable)) == .notSent(.budgetUnverifiable))
    #expect(EvalStatus.notSent(.budgetUnverifiable).stopsRemaining)
  }
}

/// 5件の架空の発話
private let fiveSamples: [EvaluationSample] = (1...5).map {
  EvaluationSample(
    id: "N\($0)", category: .japanese, reference: "えーと\($0)件目の会議は延期です", fillers: ["えーと"])
}

/// 呼び出しごとに決めた結果を順に返すプロバイダー（ネットワークに出ない）
private actor SequenceProvider: AIProvider {
  nonisolated let destination: CloudAIProviderKind = .claude
  nonisolated var isTokenBilled: Bool { true }
  /// `nil` の成功は入力をそのまま返す
  private var results: [Result<String?, AIProviderError>]
  private(set) var callCount = 0

  init(_ results: [Result<String?, AIProviderError>]) {
    self.results = results
  }

  func refine(_ request: RefinementRequest) async throws(AIProviderError) -> RefinementResponse {
    callCount += 1
    let result = results.isEmpty ? .failure(.invalidResponse) : results.removeFirst()
    return RefinementResponse(
      text: try result.get() ?? request.text, usage: TokenUsage(inputTokens: 10, outputTokens: 5))
  }
}
