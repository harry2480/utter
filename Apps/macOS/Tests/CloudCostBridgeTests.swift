import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

struct CloudCostBridgeTests {
  private func settings(limit: Decimal = 1) throws -> AppSettings {
    AppSettings(
      priceTable: PriceTableSetting(
        currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
        prices: [
          try #require(
            ModelPriceSetting(model: "model-a", inputPerMillionTokens: 1, outputPerMillionTokens: 5)
          )
        ]),
      monthlyBudget: MonthlyBudgetSetting(limitAmount: limit, currencyCode: "USD"))
  }

  private func configuration(
    _ settings: AppSettings, sending: Bool = false
  ) throws -> CloudCostBridge.Configuration {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let date = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23)))
    return try CloudCostBridge.configuration(
      for: settings, at: date, in: calendar, sending: sending)
  }

  @Test("AI-05: 保存した単価表を更新日つきの単価表に変換する")
  func priceTableConversion() throws {
    let table = try #require(CloudCostBridge.priceTable(from: try settings().priceTable))
    #expect(table.currency.code == "USD")
    #expect(table.updatedOn == (try CivilDate(year: 2026, month: 10, day: 1)))
    #expect(table.price(for: "model-a")?.outputPerMillionTokens == 5)
  }

  @Test("AI-05: 更新日か通貨がない単価表は変換しない")
  func incompletePriceTableIsNotConverted() {
    #expect(CloudCostBridge.priceTable(from: PriceTableSetting(currencyCode: "USD")) == nil)
    #expect(
      CloudCostBridge.priceTable(
        from: PriceTableSetting(updatedOn: CalendarDay(year: 2026, month: 1, day: 1))) == nil)
  }

  @Test("AI-05: 集計月は注入した暦で決める")
  func monthUsesInjectedCalendar() throws {
    let configuration = try configuration(try settings())
    #expect(configuration.month == (try YearMonth(year: 2026, month: 10)))
    #expect(configuration.usageMonth == (try UsageMonth(year: 2026, month: 10)))
  }

  @Test("AI-05: 台帳は予算の通貨の累計だけから復元する")
  func ledgerUsesBudgetCurrencyOnly() throws {
    let store = MonthlyUsageStore(database: try UtterDatabase.inMemory())
    try store.record(2, currencyCode: "USD", in: UsageMonth(year: 2026, month: 10))
    try store.record(9, currencyCode: "JPY", in: UsageMonth(year: 2026, month: 10))

    let ledger = try CloudCostBridge.ledger(
      currency: try CostCurrency(code: "USD"), entries: try store.entries())

    #expect(ledger.spent(in: try YearMonth(year: 2026, month: 10)) == 2)
  }

  @Test("AI-04, AI-05: 今月に別の通貨の記録があれば BudgetGuard を作らない（予算の枠を戻さない）")
  func budgetGuardRefusesMixedCurrencyMonth() throws {
    let store = MonthlyUsageStore(database: try UtterDatabase.inMemory())
    try store.record(9, currencyCode: "JPY", in: UsageMonth(year: 2026, month: 10))
    let configuration = try configuration(try settings())

    #expect(throws: CloudCostBridge.Unavailable.usageInOtherCurrency) {
      try CloudCostBridge.makeBudgetGuard(configuration: configuration, usageStore: store)
    }
  }

  @Test("AI-04, AI-05: BudgetGuard は保存済みの累計で予算を判定し、記録した推定費用を保存する")
  func budgetGuardIsWiredToUsageStore() async throws {
    let store = MonthlyUsageStore(database: try UtterDatabase.inMemory())
    let usageMonth = try UsageMonth(year: 2026, month: 10)
    try store.record(Decimal(string: "0.5")!, currencyCode: "USD", in: usageMonth)
    let configuration = try configuration(try settings(limit: 1))
    let budgetGuard = try CloudCostBridge.makeBudgetGuard(
      configuration: configuration, usageStore: store)

    // 入力 10 万トークン（0.1 USD）＋出力 2 万トークン（0.1 USD）
    let usage = TokenUsage(inputTokens: 100_000, outputTokens: 20_000)
    let reservation = try await budgetGuard.reserve(
      model: "model-a", expectedUsage: usage, in: configuration.month)
    await budgetGuard.settle(reservation, actualUsage: usage)

    #expect(try store.spent(in: usageMonth, currencyCode: "USD") == Decimal(string: "0.7")!)
    #expect(!(await budgetGuard.hasPersistenceFailure))

    // 累計 0.7 に 0.4 を足すと上限 1 を超える
    let large = TokenUsage(inputTokens: 400_000, outputTokens: 0)
    await #expect(throws: AIProviderError.budgetExceeded) {
      try await budgetGuard.reserve(model: "model-a", expectedUsage: large, in: configuration.month)
    }
  }

  @Test("AI-05: 推定費用の累計を保存したら1回知らせる")
  func notifiesAfterRecording() async throws {
    let store = MonthlyUsageStore(database: try UtterDatabase.inMemory())
    let configuration = try configuration(try settings(limit: 1))
    try await confirmation { recorded in
      let budgetGuard = try CloudCostBridge.makeBudgetGuard(
        configuration: configuration, usageStore: store, didRecord: { recorded() })
      let usage = TokenUsage(inputTokens: 100_000, outputTokens: 0)
      let reservation = try await budgetGuard.reserve(
        model: "model-a", expectedUsage: usage, in: configuration.month)
      await budgetGuard.settle(reservation, actualUsage: usage)
    }
  }

  // MARK: 上限なしと円の予算（AI-04, AI-05 の macOS の例外）

  @Test("AI-04: 月次予算も単価表もなければ、送信では空のドルの単価表で上限なしにし、表示では推定費用を出さない")
  func missingBudgetAndPriceTableIsUnlimitedOnlyForSending() throws {
    let configuration = try configuration(AppSettings(), sending: true)
    #expect(configuration.budget.isUnlimited)
    #expect(configuration.priceTable.prices.isEmpty)
    #expect(throws: CloudCostBridge.Unavailable.priceTableIncomplete) {
      try self.configuration(AppSettings())
    }
  }

  @Test("AI-05: 更新日だけがあって単価が1つもないときも、表示では推定費用を出さず、送信は許す")
  func priceTableWithoutPricesIsIncompleteOnlyForDisplay() throws {
    var settings = try settings()
    settings.monthlyBudget = nil
    settings.priceTable = PriceTableSetting(
      currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1), prices: [])
    #expect(throws: CloudCostBridge.Unavailable.priceTableIncomplete) {
      try configuration(settings)
    }
    #expect(try configuration(settings, sending: true).budget.isUnlimited)
  }

  @Test("AI-05: 今月に単価なしの送信があれば、推定費用に含まない分があると分かる", arguments: [true, false])
  func summaryTellsUnpricedUsage(isPriced: Bool) throws {
    let database = try UtterDatabase.inMemory()
    let configuration = try configuration(try settings())
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let date = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 10, day: 5)))
    try UsageEventStore(database: database).record(
      UsageEvent(
        occurredAt: date, purpose: .translation, destination: .claude, model: "m",
        inputTokens: 10, outputTokens: 5,
        estimatedCost: isPriced
          ? .init(
            amount: 1, currencyCode: "USD",
            priceTableUpdatedOn: try #require(UsageDate(year: 2026, month: 10, day: 1))) : nil,
        outcome: .succeeded),
      calendar: calendar)

    let summary = try CloudCostBridge.estimatedCostSummary(
      configuration: configuration, usageStore: MonthlyUsageStore(database: database),
      usesStatistics: true)
    #expect(summary.excludesUnpricedUsage == !isPriced)

    // 統計を記録しない設定では、残っている記録で判定しない
    let withoutStatistics = try CloudCostBridge.estimatedCostSummary(
      configuration: configuration, usageStore: MonthlyUsageStore(database: database),
      usesStatistics: false)
    #expect(!withoutStatistics.excludesUnpricedUsage)
  }

  @Test("AI-05: 円の予算はレートでドルに直し、多めに許さないよう切り捨てる")
  func yenBudgetIsConvertedToDollars() throws {
    var settings = try settings()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 1000, currencyCode: "JPY")
    settings.yenPerDollar = 150
    let budget = try configuration(settings).budget
    #expect(budget.currency.code == "USD")
    #expect(!budget.isUnlimited)
    #expect(budget.limitAmount == Decimal(string: "6.666666")!)
  }

  @Test("AI-05: 円とドル以外の組み合わせは換算しない")
  func otherCurrencyIsNotConverted() throws {
    var settings = try settings()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 1000, currencyCode: "EUR")
    settings.yenPerDollar = 150
    #expect(throws: CloudCostBridge.Unavailable.currencyMismatch) {
      try configuration(settings)
    }
  }
}
