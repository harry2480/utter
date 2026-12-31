import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// ホームの「今月の料金（目安）」（WIN-04, AI-05）
@MainActor
struct HomeCostStateTests {
  private func state(
    spent: Decimal, limit: Decimal?, excludesUnpriced: Bool = false
  ) throws -> HomeCostState {
    let dollar = try CostCurrency(code: "USD")
    let month = try YearMonth(year: 2026, month: 12)
    let budget =
      try limit.map { try MonthlyBudget(limitAmount: $0, currency: dollar) }
      ?? MonthlyBudget.unlimited(currency: dollar)
    let summary = try EstimatedCostSummary(
      month: month, budget: budget,
      ledger: try MonthlyUsageLedger(currency: dollar, spentByMonth: [month: spent]),
      priceTable: try PriceTable(
        currency: dollar, updatedOn: try CivilDate(year: 2026, month: 11, day: 1),
        prices: [try ModelPrice(model: "m", inputPerMillionTokens: 1, outputPerMillionTokens: 1)]),
      excludesUnpricedUsage: excludesUnpriced)
    return HomeCostState(cost: .summary(summary)) {
      CostDisplay(
        summary: $0, settings: AppSettings(), locale: Locale(identifier: "en_US"))
    }
  }

  @Test("AI-05: 上限がないときは金額と、上限を決めていないことを出す")
  func unlimited() throws {
    let state = try state(spent: 1.5, limit: nil)
    #expect(state.value == "$1.50")
    #expect(state.detail == "月の上限は決めていません")
  }

  @Test("AI-05: 単価がなく金額に含まれない送信があれば、含まないことを添える")
  func excludesUnpriced() throws {
    let state = try state(spent: 1.5, limit: nil, excludesUnpriced: true)
    #expect(state.value == "$1.50")
    #expect(state.detail == "月の上限は決めていません。単価がないモデルの分は含みません")
  }

  @Test("AI-04: 上限があるときは残りを、使い切ったら止めていることを出す")
  func limited() throws {
    #expect(try state(spent: 2, limit: 10).detail == "上限 $10.00 まで、あと $8.00")
    #expect(try state(spent: 10, limit: 10).detail.contains("料金がかかる送信を止めています"))
  }

  @Test("AI-05: 計算できない・読めないときは 0 と見せない")
  func unavailable() {
    for cost in [
      SettingsModel.CostState.unavailable(.exchangeRateUnavailable),
      .unavailable(.priceTableIncomplete), .unavailable(.currencyMismatch), .unreadable,
    ] {
      let state = HomeCostState(cost: cost) { CostDisplay(summary: $0, settings: AppSettings()) }
      #expect(state.value == "—")
      #expect(!state.detail.isEmpty)
    }
  }
}
