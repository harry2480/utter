import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// 設定の「AIと料金」に出す使用量の状態（#297）
@MainActor
struct UsageStatisticsModelTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }()

  private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
  }

  private func record(
    _ store: UsageEventStore, at date: Date, amount: Decimal, currency: String = "JPY"
  ) throws {
    try store.record(
      UsageEvent(
        occurredAt: date, purpose: .refinement, destination: .claude, model: "m",
        inputTokens: 10, outputTokens: 5,
        estimatedCost: UsageEvent.EstimatedCost(
          amount: amount, currencyCode: currency,
          priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!),
        outcome: .succeeded),
      calendar: calendar)
  }

  private func model(
    _ store: UsageEventStore, now: Date, enabled: Bool = true
  ) -> UsageStatisticsModel {
    UsageStatisticsModel { [calendar] period in
      try store.usageStatisticsStatus(
        period: period, asOf: now, calendar: calendar, isRecordingEnabled: enabled)
    }
  }

  private func summary(spent: Decimal, month: Int = 12) throws -> EstimatedCostSummary {
    let yen = try CostCurrency(code: "JPY")
    let yearMonth = try YearMonth(year: 2026, month: month)
    return try EstimatedCostSummary(
      month: yearMonth, budget: try MonthlyBudget(limitAmount: 1_000, currency: yen),
      ledger: try MonthlyUsageLedger(currency: yen, spentByMonth: [yearMonth: spent]),
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 11, day: 1),
        prices: [try ModelPrice(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1)]
      ))
  }

  @Test("「記録しない」ときは記録なしの状態で、予算の進みも出さない")
  func notRecording() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    let model = model(store, now: date(2026, 12, 5), enabled: false)
    await model.reload()
    #expect(model.state == .notRecording)
    #expect(model.budgetProgress(summary: try summary(spent: 100)) == nil)
  }

  @Test("予算の進みは今月の内訳と月の合計の差・経過日数から出す。先月を選んでいても今月で出す")
  func budgetProgressUsesThisMonth() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    try record(store, at: date(2026, 12, 2), amount: 40)
    try record(store, at: date(2026, 11, 20), amount: 500)
    let model = model(store, now: date(2026, 12, 5))
    model.period = .lastMonth
    await model.reload()
    guard case .recorded(let report) = model.state else {
      Issue.record("記録ありにならない")
      return
    }
    #expect(report.costTotals == ["JPY": 500])
    let progress = try #require(model.budgetProgress(summary: try summary(spent: 100)))
    #expect(progress.spent == 100)
    #expect(progress.unattributed == 60)
    #expect(progress.projectedMonthEnd == 620)
  }

  @Test("予算の進みは、推定費用がない・別の月の推定費用では出さない")
  func budgetProgressRequiresSummaryOfThisMonth() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    let model = model(store, now: date(2026, 12, 5))
    await model.reload()
    #expect(model.budgetProgress(summary: nil) == nil)
    #expect(model.budgetProgress(summary: try summary(spent: 1, month: 11)) == nil)
    #expect(model.budgetProgress(summary: try summary(spent: 1)) != nil)
  }

  @Test("読めないときは失敗の状態")
  func failure() async {
    let model = UsageStatisticsModel { _ in throw CancellationError() }
    await model.reload()
    #expect(model.state == .failed)
  }
}
