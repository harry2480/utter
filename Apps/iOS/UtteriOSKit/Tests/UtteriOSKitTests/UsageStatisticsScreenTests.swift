import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 設定の「使用量」の料金と、予算の進み（#297）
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

  private func model(costs: [(Date, Decimal, String)], now: Date) throws -> UsageStatisticsModel {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    for (day, amount, currency) in costs {
      try store.record(
        UsageEvent(
          occurredAt: day, purpose: .refinement, destination: .claude, model: "m",
          inputTokens: 1, outputTokens: 1,
          estimatedCost: UsageEvent.EstimatedCost(
            amount: amount, currencyCode: currency,
            priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!),
          outcome: .succeeded),
        calendar: calendar)
    }
    return UsageStatisticsModel { [calendar] period in
      try store.usageStatisticsStatus(
        period: period, asOf: now, calendar: calendar, isRecordingEnabled: true)
    }
  }

  private func overview(
    _ model: UsageStatisticsModel, progress: MonthlyBudgetProgress? = nil
  ) throws -> UsageCostOverview {
    guard case .recorded(let report) = model.state else {
      throw CancellationError()
    }
    return model.costOverview(report, progress: progress)
  }

  @Test("AI-04, AI-08: 月の上限を決めていなくても、使った金額と月末の見込みを通貨ごとに出す")
  func costOverviewWithoutBudget() async throws {
    let model = try model(
      costs: [(date(2026, 12, 1), 30, "JPY"), (date(2026, 12, 2), 4, "USD")],
      now: date(2026, 12, 4))
    await model.reload()
    let overview = try overview(model)
    #expect(overview.spent == ["JPY": 30, "USD": 4])
    #expect(overview.projectedMonthEnd == ["JPY": 232.5, "USD": 31])
  }

  @Test("AI-08: 月末の見込みは3日目から出し、先月では出さない")
  func costOverviewProjectionPeriod() async throws {
    let model = try model(
      costs: [(date(2026, 11, 5), 50, "JPY"), (date(2026, 12, 1), 30, "JPY")],
      now: date(2026, 12, 2))
    await model.reload()
    #expect(try overview(model).projectedMonthEnd == [:])

    model.period = .lastMonth
    await model.reload()
    let lastMonth = try overview(model)
    #expect(lastMonth.spent == ["JPY": 50])
    #expect(lastMonth.projectedMonthEnd == nil)
  }

  @Test("AI-04: 統計を消した後も、上限の判定に使う今月の合計を使った金額に出す")
  func costOverviewWithBudget() async throws {
    let model = try model(costs: [(date(2026, 12, 1), 30, "JPY")], now: date(2026, 12, 4))
    await model.reload()
    let progress = model.budgetProgress(cost: .summary(try summary(spent: 40)))
    let overview = try overview(model, progress: progress)
    #expect(overview.spent == ["JPY": 40])
    #expect(overview.projectedMonthEnd == ["JPY": 310])
  }

  @Test("AI-04: 上限を月の途中で決めても、その前に使った分が使った金額から消えない")
  func costOverviewKeepsCostBeforeBudget() async throws {
    let model = try model(costs: [(date(2026, 12, 1), 30, "JPY")], now: date(2026, 12, 4))
    await model.reload()
    let progress = model.budgetProgress(cost: .summary(try summary(spent: 10)))
    let overview = try overview(model, progress: progress)
    #expect(overview.spent == ["JPY": 30])
    #expect(overview.projectedMonthEnd == ["JPY": 232.5])
  }
}
