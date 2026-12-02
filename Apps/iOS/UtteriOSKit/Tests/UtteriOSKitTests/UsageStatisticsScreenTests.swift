import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 設定の「使用量と費用」の予算の進み（#297）
@MainActor
struct UsageStatisticsScreenTests {
  private let calendar = Calendar(identifier: .gregorian)

  private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
  }

  private func summary(spent: Decimal) throws -> EstimatedCostSummary {
    let yen = try CostCurrency(code: "JPY")
    let month = try YearMonth(year: 2026, month: 12)
    return try EstimatedCostSummary(
      month: month, budget: try MonthlyBudget(limitAmount: 1_000, currency: yen),
      ledger: try MonthlyUsageLedger(currency: yen, spentByMonth: [month: spent]),
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 11, day: 1),
        prices: [try ModelPrice(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1)]
      ))
  }

  @Test("推定費用を出せるときだけ、今月の内訳との差と月末の見込みを出す")
  func budgetProgress() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    try store.record(
      UsageEvent(
        occurredAt: date(2026, 12, 1), purpose: .refinement, destination: .claude, model: "m",
        inputTokens: 1, outputTokens: 1,
        estimatedCost: UsageEvent.EstimatedCost(
          amount: 30, currencyCode: "JPY",
          priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!),
        outcome: .succeeded),
      calendar: calendar)
    let now = date(2026, 12, 4)
    let model = UsageStatisticsModel { [calendar] period in
      try store.usageStatisticsStatus(
        period: period, asOf: now, calendar: calendar, isRecordingEnabled: true)
    }
    await model.reload()
    let progress = try #require(model.budgetProgress(cost: .summary(try summary(spent: 40))))
    #expect(progress.unattributed == 10)
    #expect(progress.projectedMonthEnd == 310)
    #expect(model.budgetProgress(cost: .unavailable(.budgetNotSet)) == nil)
    #expect(model.budgetProgress(cost: .loading) == nil)
  }
}
