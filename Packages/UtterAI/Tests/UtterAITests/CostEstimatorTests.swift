import Foundation
import Testing

@testable import UtterAI

struct CostEstimatorTests {
  private let yen = try! CostCurrency(code: "JPY")

  private func priceTable(
    currency: CostCurrency? = nil,
    prices: [ModelPrice]? = nil
  ) throws -> PriceTable {
    try PriceTable(
      currency: currency ?? yen,
      updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
      prices: prices ?? [
        try ModelPrice(
          model: "small-model",
          inputPerMillionTokens: Decimal(100),
          outputPerMillionTokens: Decimal(500))
      ]
    )
  }

  @Test("AI-05: 金額は浮動小数の誤差を出さない（端数が正確に出る）")
  func keepsExactDecimalAmounts() throws {
    let estimator = CostEstimator(priceTable: try priceTable())
    let usage = TokenUsage(inputTokens: 1, outputTokens: 3)

    let cost = try estimator.estimate(model: "small-model", usage: usage)

    // 1 × 100 / 1e6 + 3 × 500 / 1e6 = 0.0001 + 0.0015 = 0.0016
    #expect(cost.amount == Decimal(string: "0.0016"))
    #expect(cost.currency == yen)
  }

  @Test("AI-05: 単価表にないモデルは推定不可として扱い、0 円にしない")
  func unknownModelIsNotZero() throws {
    let estimator = CostEstimator(priceTable: try priceTable())

    #expect(throws: CostEstimationError.unknownModel("missing-model")) {
      try estimator.estimate(
        model: "missing-model", usage: TokenUsage(inputTokens: 10, outputTokens: 10))
    }
  }

  @Test("AI-05: 負のトークン数は推定しない")
  func rejectsNegativeTokenCount() throws {
    let estimator = CostEstimator(priceTable: try priceTable())

    #expect(throws: CostEstimationError.negativeTokenCount) {
      try estimator.estimate(
        model: "small-model", usage: TokenUsage(inputTokens: -1, outputTokens: 0))
    }
    #expect(throws: CostEstimationError.negativeTokenCount) {
      try estimator.estimate(
        model: "small-model", usage: TokenUsage(inputTokens: 0, outputTokens: -1))
    }
  }

  @Test("AI-05: 同じモデル名の単価を2つ持つ単価表は拒否する")
  func rejectsDuplicateModels() throws {
    let price = try ModelPrice(
      model: "dup", inputPerMillionTokens: Decimal(1), outputPerMillionTokens: Decimal(1))

    #expect(throws: PricingError.duplicateModel("dup")) {
      try PriceTable(
        currency: yen,
        updatedOn: try CivilDate(year: 2026, month: 10, day: 1),
        prices: [price, price])
    }
  }
}
