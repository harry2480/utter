import Foundation
import Testing

@testable import UtterAI

struct BudgetGuardTests {
  private let yen = try! CostCurrency(code: "JPY")
  private let october = try! YearMonth(year: 2026, month: 10)

  /// 1トークン 1 円の単価表と、上限 100 円の予算を持つ BudgetGuard
  private func makeGuard(spent: Int = 0) throws -> BudgetGuard {
    let estimator = CostEstimator(
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
        prices: [
          try ModelPrice(
            model: "m", inputPerMillionTokens: Decimal(1_000_000),
            outputPerMillionTokens: Decimal(1_000_000))
        ]))
    var ledger = MonthlyUsageLedger(currency: yen)
    try ledger.record(EstimatedCost(amount: Decimal(spent), currency: yen), in: october)
    return BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(100), currency: yen), estimator: estimator,
      ledger: ledger)
  }

  private func usage(_ tokens: Int) -> TokenUsage {
    TokenUsage(inputTokens: tokens, outputTokens: 0)
  }

  @Test("AI-05: 予約中の見込み費用も判定に含め、並行送信で上限を超えて許可しない")
  func includesReservationsInDecision() async throws {
    let budgetGuard = try makeGuard(spent: 40)

    let first = try await budgetGuard.reserve(model: "m", expectedUsage: usage(30), in: october)
    let second = try await budgetGuard.reserve(model: "m", expectedUsage: usage(30), in: october)
    await #expect(throws: AIProviderError.budgetExceeded) {
      try await budgetGuard.reserve(model: "m", expectedUsage: usage(1), in: october)
    }

    #expect(first.amount == 30)
    #expect(second.amount == 30)
  }

  @Test("AI-05: 同時に予約しても、上限に収まる件数だけ許可する")
  func concurrentReservationsStayWithinBudget() async throws {
    let budgetGuard = try makeGuard()
    let month = october

    let allowed = await withTaskGroup(of: Bool.self) { group in
      for _ in 0..<10 {
        group.addTask {
          (try? await budgetGuard.reserve(
            model: "m", expectedUsage: TokenUsage(inputTokens: 30, outputTokens: 0), in: month))
            != nil
        }
      }
      return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
    }

    #expect(allowed == 3)
  }

  @Test("AI-05: 確定すると実際の使用量の推定費用を記録し、予約を解放する")
  func settlesWithActualUsage() async throws {
    let budgetGuard = try makeGuard()
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(80), in: october)

    let recorded = await budgetGuard.settle(reservation, actualUsage: usage(20))

    #expect(
      recorded
        == RecordedEstimatedCost(cost: EstimatedCost(amount: 20, currency: yen), month: october))
    #expect(await budgetGuard.ledger.spent(in: october) == 20)
    _ = try await budgetGuard.reserve(model: "m", expectedUsage: usage(80), in: october)
  }

  @Test(
    "AI-05: 実際の使用量が不明・推定不可なら予約した見込み費用を記録する",
    arguments: [nil, TokenUsage(inputTokens: -1, outputTokens: 0)])
  func settlesWithReservedAmountWhenUsageUnknown(_ actual: TokenUsage?) async throws {
    let budgetGuard = try makeGuard()
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(30), in: october)

    let recorded = await budgetGuard.settle(reservation, actualUsage: actual)

    #expect(
      recorded
        == RecordedEstimatedCost(cost: EstimatedCost(amount: 30, currency: yen), month: october))
    #expect(await budgetGuard.ledger.spent(in: october) == 30)
  }

  @Test("AI-05: 確定・取り消し済みの予約をもう一度確定しても記録しない")
  func settlingTwiceRecordsOnce() async throws {
    let budgetGuard = try makeGuard()
    let settled = try await budgetGuard.reserve(model: "m", expectedUsage: usage(30), in: october)
    let cancelled = try await budgetGuard.reserve(model: "m", expectedUsage: usage(30), in: october)

    #expect(await budgetGuard.settle(settled, actualUsage: usage(30)) != nil)
    #expect(await budgetGuard.settle(settled, actualUsage: usage(30)) == nil)
    await budgetGuard.cancel(cancelled)
    #expect(await budgetGuard.settle(cancelled, actualUsage: usage(30)) == nil)

    #expect(await budgetGuard.ledger.spent(in: october) == 30)
  }

  @Test("AI-05: 別の BudgetGuard の予約は確定も取り消しもしない")
  func ignoresReservationFromOtherGuard() async throws {
    let first = try makeGuard()
    let second = try makeGuard()
    let own = try await second.reserve(model: "m", expectedUsage: usage(70), in: october)
    let foreign = try await first.reserve(model: "m", expectedUsage: usage(30), in: october)

    #expect(await second.settle(foreign, actualUsage: usage(30)) == nil)
    await second.cancel(foreign)

    #expect(await second.ledger.spent(in: october) == 0)
    await #expect(throws: AIProviderError.budgetExceeded) {
      try await second.reserve(model: "m", expectedUsage: usage(31), in: october)
    }
    await second.settle(own, actualUsage: usage(70))
    #expect(await second.ledger.spent(in: october) == 70)
  }

  @Test("AI-05: 取り消すと台帳に記録せず予約を解放する")
  func cancelReleasesReservation() async throws {
    let budgetGuard = try makeGuard(spent: 40)
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(60), in: october)

    await budgetGuard.cancel(reservation)

    #expect(await budgetGuard.ledger.spent(in: october) == 40)
    _ = try await budgetGuard.reserve(model: "m", expectedUsage: usage(60), in: october)
  }

  @Test("AI-05: 推定できない送信は予約せず、上限超過ではなく確かめられないとして拒否する")
  func doesNotReserveUnknownModel() async throws {
    let budgetGuard = try makeGuard()

    await #expect(throws: AIProviderError.budgetUnverifiable) {
      try await budgetGuard.reserve(model: "unknown", expectedUsage: usage(1), in: october)
    }
  }

  @Test("AI-05: 保存済みの累計から復元した台帳でも、予算判定を続ける")
  func continuesBudgetWithRestoredLedger() async throws {
    let september = try YearMonth(year: 2026, month: 9)
    let ledger = try MonthlyUsageLedger(
      currency: yen, spentByMonth: [october: Decimal(70), september: Decimal(100)])
    let budgetGuard = BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(100), currency: yen),
      estimator: CostEstimator(
        priceTable: try PriceTable(
          currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
          prices: [
            try ModelPrice(
              model: "m", inputPerMillionTokens: Decimal(1_000_000),
              outputPerMillionTokens: Decimal(1_000_000))
          ])),
      ledger: ledger)

    await #expect(throws: AIProviderError.budgetExceeded) {
      try await budgetGuard.reserve(model: "m", expectedUsage: usage(31), in: october)
    }
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(30), in: october)
    await budgetGuard.settle(reservation, actualUsage: usage(30))

    #expect(await budgetGuard.ledger.spent(in: october) == 100)
    #expect(await budgetGuard.ledger.spent(in: september) == 100)
  }

  @Test("AI-05: 実際の使用量の推定費用が数値で表せなければ、予約した見込み費用を記録する")
  func settlesWithReservedAmountWhenActualCostOverflows() async throws {
    let budgetGuard = BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(100), currency: yen),
      estimator: CostEstimator(
        priceTable: try PriceTable(
          currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
          prices: [
            try ModelPrice(
              model: "m", inputPerMillionTokens: Decimal(1_000_000),
              outputPerMillionTokens: Decimal.greatestFiniteMagnitude)
          ])),
      ledger: MonthlyUsageLedger(currency: yen))
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(30), in: october)

    let recorded = await budgetGuard.settle(
      reservation, actualUsage: TokenUsage(inputTokens: 0, outputTokens: 2_000_000))

    #expect(recorded?.cost.amount == 30)
    #expect(await budgetGuard.ledger.spent(in: october) == 30)
  }

  @Test("AI-04: 推定費用を永続化できなければ、以降の予約を拒否する")
  func rejectsReservationsAfterPersistenceFailure() async throws {
    struct SaveFailed: Error {}
    let budgetGuard = BudgetGuard(
      budget: try MonthlyBudget(limitAmount: Decimal(100), currency: yen),
      estimator: CostEstimator(
        priceTable: try PriceTable(
          currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
          prices: [
            try ModelPrice(
              model: "m", inputPerMillionTokens: Decimal(1_000_000),
              outputPerMillionTokens: Decimal(1_000_000))
          ])),
      ledger: MonthlyUsageLedger(currency: yen),
      onRecord: { _ in throw SaveFailed() })
    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(10), in: october)

    let recorded = await budgetGuard.settle(reservation, actualUsage: usage(10))

    // メモリの台帳には記録し、記録額も返す
    #expect(recorded?.cost.amount == 10)
    #expect(await budgetGuard.ledger.spent(in: october) == 10)
    #expect(await budgetGuard.hasPersistenceFailure)
    await #expect(throws: AIProviderError.budgetUnverifiable) {
      try await budgetGuard.reserve(model: "m", expectedUsage: usage(1), in: october)
    }
  }

  @Test("AI-04: 上限なしの予算は、累計がいくらでも許可し、推定できる費用は記録する")
  func unlimitedAllowsAndRecords() async throws {
    let estimator = CostEstimator(
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
        prices: [
          try ModelPrice(
            model: "m", inputPerMillionTokens: Decimal(1_000_000),
            outputPerMillionTokens: Decimal(1_000_000))
        ]))
    var ledger = MonthlyUsageLedger(currency: yen)
    try ledger.record(EstimatedCost(amount: Decimal(1_000_000), currency: yen), in: october)
    let budgetGuard = BudgetGuard(
      budget: .unlimited(currency: yen), estimator: estimator, ledger: ledger)

    let reservation = try await budgetGuard.reserve(
      model: "m", expectedUsage: usage(30), in: october)
    let recorded = await budgetGuard.settle(reservation, actualUsage: usage(20))

    #expect(reservation.amount == 30)
    #expect(recorded?.cost.amount == 20)
    #expect(await budgetGuard.ledger.spent(in: october) == 1_000_020)
  }

  @Test("AI-04: 上限なしの予算は、単価表にないモデルでも許可し、見込み費用は 0 にする")
  func unlimitedAllowsUnpricedModel() async throws {
    let estimator = CostEstimator(
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1), prices: []))
    let budgetGuard = BudgetGuard(
      budget: .unlimited(currency: yen), estimator: estimator,
      ledger: MonthlyUsageLedger(currency: yen))

    let reservation = try await budgetGuard.reserve(
      model: "unknown", expectedUsage: usage(30), in: october)

    #expect(reservation.amount == 0)
  }

  @Test("AI-04: 上限なしでも、予算と単価表の通貨が違えば許可しない")
  func unlimitedRejectsCurrencyMismatch() async throws {
    let dollar = try CostCurrency(code: "USD")
    let estimator = CostEstimator(
      priceTable: try PriceTable(
        currency: dollar, updatedOn: try CivilDate(year: 2026, month: 10, day: 1), prices: []))
    let budgetGuard = BudgetGuard(
      budget: .unlimited(currency: yen), estimator: estimator,
      ledger: MonthlyUsageLedger(currency: yen))

    await #expect(throws: AIProviderError.budgetUnverifiable) {
      try await budgetGuard.reserve(model: "m", expectedUsage: usage(1), in: october)
    }
  }
}
