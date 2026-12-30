import Foundation
import UtterAI
import UtterPersistence

/// 保存した予算・単価表・推定費用の累計（UtterPersistence）を、UtterAI の費用制御の型へつなぐ（AI-04, AI-05）。
///
/// UtterAI と UtterPersistence は互いに依存しないため、橋渡しはアプリが行う。
/// 設定画面の推定費用の表示と、整形の送信前の予算判定（`BudgetGuard`）は、同じ変換を使う。
/// 変換できない設定（通貨・更新日が未設定など）は `nil` にし、0 円や仮の値で補わない。
///
/// 月次予算が未設定なら上限なしで送る（AI-04）。推定できる費用は記録する。
/// 円で入れた月次予算は、自動で取った為替レート（`AppSettings.yenPerDollar`）でドルに直して判定する
/// （AI-05 の macOS の例外）。推定費用と月の累計はドルのまま記録し、為替が動いても過去の記録は変えない。
enum CloudCostBridge {
  /// 円の月次予算の通貨コード
  static let yenCode = "JPY"
  /// 単価表の通貨コード（各社の公開価格に合わせてドルに固定する）
  static let dollarCode = "USD"

  /// 予算の判定・表示に使う値がそろわない理由
  enum Unavailable: Error, Hashable, Sendable {
    /// 円の月次予算をドルに直すレートを、まだ取れていない
    case exchangeRateUnavailable
    /// 単価表の通貨か更新日が未設定、または単価が1つもない
    case priceTableIncomplete
    /// 予算と単価表の通貨が異なる（為替換算はしない）
    case currencyMismatch
    /// 年月を集計に使える範囲で表せない
    case invalidMonth
    /// 今月、予算と異なる通貨の推定費用が記録されている（月の途中で通貨を変えた）。
    /// 換算できない既存の消費を 0 とみなして予算の枠を戻さないよう、表示も判定もしない
    case usageInOtherCurrency
  }

  /// 予算・単価表・集計月をそろえた値
  struct Configuration: Sendable {
    let budget: MonthlyBudget
    let priceTable: PriceTable
    let month: YearMonth
    let usageMonth: UsageMonth
  }

  /// 設定と現在時刻から、今月の予算判定に使う値を作る。
  ///
  /// - Parameter sending: 送信の判定に使うか。月次予算も単価もないとき、送信では空のドルの単価表で上限なしにして送る
  ///   （AI-04）。表示では推定費用を 0 として出さないよう `priceTableIncomplete` を投げる
  static func configuration(
    for settings: AppSettings, at date: Date, in calendar: Calendar, sending: Bool = false
  ) throws(Unavailable) -> Configuration {
    let priceTable: PriceTable
    if let table = Self.priceTable(from: settings.priceTable) {
      priceTable = table
    } else if sending, settings.monthlyBudget == nil,
      let table = emptyDollarPriceTable(at: date, in: calendar)
    {
      // 上限なしなら、単価表がなくても送る（AI-04）。費用は推定できないため記録しない
      priceTable = table
    } else {
      throw .priceTableIncomplete
    }
    let budget = try budget(from: settings, priceCurrency: priceTable.currency)
    guard budget.currency == priceTable.currency else { throw .currencyMismatch }
    // 更新日だけで単価が1つもない表では、表示する推定費用を出せない
    guard sending || !priceTable.prices.isEmpty else { throw .priceTableIncomplete }
    let components = calendar.dateComponents([.year, .month], from: date)
    guard let year = components.year, let monthNumber = components.month,
      let month = try? YearMonth(year: year, month: monthNumber),
      let usageMonth = try? UsageMonth(year: year, month: monthNumber)
    else { throw .invalidMonth }
    return Configuration(
      budget: budget, priceTable: priceTable, month: month, usageMonth: usageMonth)
  }

  /// 月次予算を、単価表の通貨の予算にする。未設定なら上限なし。円の予算はレートでドルに直す
  static func budget(
    from settings: AppSettings, priceCurrency: CostCurrency
  ) throws(Unavailable) -> MonthlyBudget {
    guard let setting = settings.monthlyBudget else { return .unlimited(currency: priceCurrency) }
    guard let currency = try? CostCurrency(code: setting.currencyCode) else {
      throw .currencyMismatch
    }
    if currency == priceCurrency {
      guard let budget = try? MonthlyBudget(limitAmount: setting.limitAmount, currency: currency)
      else { throw .currencyMismatch }
      return budget
    }
    guard setting.currencyCode == yenCode, priceCurrency.code == dollarCode else {
      throw .currencyMismatch
    }
    guard let rate = settings.yenPerDollar else { throw .exchangeRateUnavailable }
    // 上限をドルに直す。少し多めに許すことのないよう、ドルの小数第 6 位で切り捨てる
    var dollars = setting.limitAmount / rate
    var rounded = Decimal()
    NSDecimalRound(&rounded, &dollars, 6, .down)
    guard let budget = try? MonthlyBudget(limitAmount: rounded, currency: priceCurrency) else {
      throw .exchangeRateUnavailable
    }
    return budget
  }

  /// 上限なしで単価表がないときに使う、空のドルの単価表。更新日は今日にする（推定には使わない）
  private static func emptyDollarPriceTable(at date: Date, in calendar: Calendar) -> PriceTable? {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year, let month = components.month, let day = components.day,
      let currency = try? CostCurrency(code: dollarCode),
      let today = try? CivilDate(year: year, month: month, day: day)
    else { return nil }
    return try? PriceTable(currency: currency, updatedOn: today, prices: [])
  }

  /// 保存した単価表を UtterAI の単価表にする。通貨か更新日が未設定なら `nil`（AI-05: 単価表は更新日つき）
  static func priceTable(from setting: PriceTableSetting) -> PriceTable? {
    guard let code = setting.currencyCode, let day = setting.updatedOn,
      let currency = try? CostCurrency(code: code),
      let updatedOn = try? CivilDate(year: day.year, month: day.month, day: day.day)
    else { return nil }
    var prices: [ModelPrice] = []
    for price in setting.prices {
      guard
        let converted = try? ModelPrice(
          model: price.model, inputPerMillionTokens: price.inputPerMillionTokens,
          outputPerMillionTokens: price.outputPerMillionTokens)
      else { return nil }
      prices.append(converted)
    }
    return try? PriceTable(currency: currency, updatedOn: updatedOn, prices: prices)
  }

  /// 保存済みの累計から、予算の通貨の台帳を復元する。ほかの通貨の累計は含めない（為替換算はしない）
  static func ledger(
    currency: CostCurrency, entries: [MonthlyUsageEntry]
  ) throws -> MonthlyUsageLedger {
    var spentByMonth: [YearMonth: Decimal] = [:]
    for entry in entries where entry.currencyCode == currency.code {
      spentByMonth[try YearMonth(year: entry.month.year, month: entry.month.month)] = entry.amount
    }
    return try MonthlyUsageLedger(currency: currency, spentByMonth: spentByMonth)
  }

  /// 今月に予算と異なる通貨の記録があれば `usageInOtherCurrency` を投げる
  static func ensureNoUsageInOtherCurrency(
    configuration: Configuration, entries: [MonthlyUsageEntry]
  ) throws(Unavailable) {
    let code = configuration.budget.currency.code
    guard
      !entries.contains(where: {
        $0.month == configuration.usageMonth && $0.currencyCode != code
      })
    else { throw .usageInOtherCurrency }
  }

  /// 今月の推定費用の表示用の値（AI-05）。保存済みの累計を読むため、メインスレッドの外で呼ぶ
  /// - Parameter usesStatistics: 「統計を記録する」設定か。オフなら、残っている記録で単価なしの送信の有無を判定しない
  static func estimatedCostSummary(
    configuration: Configuration, usageStore: MonthlyUsageStore, usesStatistics: Bool
  ) throws -> EstimatedCostSummary {
    let currency = configuration.budget.currency
    let entries = try usageStore.entries()
    try ensureNoUsageInOtherCurrency(configuration: configuration, entries: entries)
    let ledger = try ledger(currency: currency, entries: entries)
    return try EstimatedCostSummary(
      month: configuration.month, budget: configuration.budget, ledger: ledger,
      priceTable: configuration.priceTable,
      excludesUnpricedUsage: usesStatistics
        && (try usageStore.excludesUnpricedUsage(in: configuration.usageMonth)))
  }

  /// 送信前の予算判定と推定費用の記録を行う `BudgetGuard` を、保存済みの累計から作る（AI-04, AI-05）。
  ///
  /// 記録のたびに推定費用を `usageStore` へ加算する。加算に失敗すると `BudgetGuard` は以降の予約を拒否する。
  /// 今月に予算と異なる通貨の記録があれば作らない（`usageInOtherCurrency`）。呼び出し側はクラウドへ送らない。
  /// 保存済みの累計を読むため、メインスレッドの外で呼ぶ
  /// - Parameter didRecord: 累計を保存できたときに呼ぶ。既定では、開いている画面に知らせる
  static func makeBudgetGuard(
    configuration: Configuration, usageStore: MonthlyUsageStore,
    didRecord: @escaping @Sendable () -> Void = notifyMonthlyCostChanged
  ) throws -> BudgetGuard {
    let currency = configuration.budget.currency
    let entries = try usageStore.entries()
    try ensureNoUsageInOtherCurrency(configuration: configuration, entries: entries)
    let ledger = try ledger(currency: currency, entries: entries)
    return BudgetGuard(
      budget: configuration.budget,
      estimator: CostEstimator(priceTable: configuration.priceTable),
      ledger: ledger,
      onRecord: { recorded in
        try usageStore.record(
          recorded.cost.amount, currencyCode: recorded.cost.currency.code,
          in: UsageMonth(year: recorded.month.year, month: recorded.month.month))
        didRecord()
      })
  }

  /// 今月の推定費用の表示が変わったことを、開いている画面に知らせる
  @Sendable static func notifyMonthlyCostChanged() {
    Task { @MainActor in
      NotificationCenter.default.post(name: .utterMonthlyCostRecorded, object: nil)
    }
  }
}

extension Notification.Name {
  /// 推定費用の今月の累計か、単価がなく累計に含まれない送信を保存した。金額・モデルは載せない
  static let utterMonthlyCostRecorded = Notification.Name("UtterMonthlyCostRecorded")
}
