import Foundation
import Testing

@testable import UtterAI

/// 統計の画面の今月の予算の進み（#297）
struct MonthlyBudgetProgressTests {
  private let yen = try! CostCurrency(code: "JPY")

  private func summary(spent: Decimal, limit: Decimal = 1_000, month: Int = 11) throws
    -> EstimatedCostSummary
  {
    let yearMonth = try YearMonth(year: 2026, month: month)
    return try EstimatedCostSummary(
      month: yearMonth, budget: try MonthlyBudget(limitAmount: limit, currency: yen),
      ledger: try MonthlyUsageLedger(currency: yen, spentByMonth: [yearMonth: spent]),
      priceTable: try PriceTable(
        currency: yen, updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
        prices: [
          try ModelPrice(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1)
        ]))
  }

  @Test("使用額と残りは予算の判定と同じ月の合計から出す")
  func spentAndRemaining() throws {
    let progress = MonthlyBudgetProgress(
      summary: try summary(spent: 300), breakdownTotal: 300, dayOfMonth: 10, daysInMonth: 30)
    #expect(progress.spent == 300)
    #expect(progress.remaining == 700)
    #expect(progress.limitAmount == 1_000)
    #expect(progress.unattributed == nil)
  }

  @Test("内訳の合計と違うときは、差を内訳に含まれない分として出す")
  func unattributed() throws {
    let progress = MonthlyBudgetProgress(
      summary: try summary(spent: 300), breakdownTotal: 120, dayOfMonth: 10, daysInMonth: 30)
    #expect(progress.unattributed == 180)
  }

  @Test("月末の見込みは3日目から（今月の使用額 ÷ 経過日数 × 月の日数）")
  func projection() throws {
    let s = try summary(spent: 300)
    #expect(
      MonthlyBudgetProgress(summary: s, breakdownTotal: 300, dayOfMonth: 1, daysInMonth: 30)
        .projectedMonthEnd == nil
    )
    #expect(
      MonthlyBudgetProgress(summary: s, breakdownTotal: 300, dayOfMonth: 2, daysInMonth: 30)
        .projectedMonthEnd == nil
    )
    #expect(
      MonthlyBudgetProgress(summary: s, breakdownTotal: 300, dayOfMonth: 3, daysInMonth: 30)
        .projectedMonthEnd
        == 3_000)
    #expect(
      MonthlyBudgetProgress(summary: s, breakdownTotal: 300, dayOfMonth: 30, daysInMonth: 30)
        .projectedMonthEnd
        == 300)
  }

  @Test("内訳の合計のほうが多いときは、内訳に含まれない分を出さない")
  func breakdownExceedsSpent() throws {
    let progress = MonthlyBudgetProgress(
      summary: try summary(spent: 100), breakdownTotal: 150, dayOfMonth: 10, daysInMonth: 30)
    #expect(progress.unattributed == nil)
  }

  @Test("月の日数は渡した値で数える（端末の暦の年に左右されない）")
  func usesGivenDayCount() throws {
    let progress = MonthlyBudgetProgress(
      summary: try summary(spent: 280, month: 2), breakdownTotal: 280, dayOfMonth: 14,
      daysInMonth: 28)
    #expect(progress.projectedMonthEnd == 560)
  }
}
