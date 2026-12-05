import Foundation
import UtterAI
import UtterPersistence

/// 今月の推定費用（ドル）の表示（AI-05）。
///
/// 円の月次予算のときは、予算の判定に使ったのと同じレートで円を並べ、上限は入力した円の値で出す（AI-05 の macOS の例外）。
/// 月次予算が未設定なら上限と残りを出さない（AI-04: 上限なし）
struct CostDisplay {
  /// 円の月次予算のときの、レートと入力した上限
  struct Yen: Hashable {
    let yenPerDollar: Decimal
    let limit: Decimal
    let publishedOn: CalendarDay?
  }

  let summary: EstimatedCostSummary
  let yen: Yen?
  private let locale: Locale

  init(summary: EstimatedCostSummary, settings: AppSettings, locale: Locale = .current) {
    self.summary = summary
    self.locale = locale
    if let budget = settings.monthlyBudget, budget.currencyCode == CloudCostBridge.yenCode,
      let rate = settings.yenPerDollar, !summary.isUnlimited
    {
      yen = Yen(
        yenPerDollar: rate, limit: budget.limitAmount,
        publishedOn: settings.yenPerDollarPublishedOn)
    } else {
      yen = nil
    }
  }

  /// 推定の金額。円の予算なら円を並べる（例：「$1.23（約 ¥198）」）
  func amount(_ value: Decimal) -> String {
    let text = Self.format(value, code: summary.currency.code, locale: locale)
    guard let yen else { return text }
    return
      "\(text)（約 \(Self.format(value * yen.yenPerDollar, code: CloudCostBridge.yenCode, locale: locale))）"
  }

  /// 上限。上限なしなら `nil`。円の予算なら入力した円の値
  var limit: String? {
    guard !summary.isUnlimited else { return nil }
    if let yen {
      return Self.format(yen.limit, code: CloudCostBridge.yenCode, locale: locale)
    }
    return Self.format(summary.limitAmount, code: summary.currency.code, locale: locale)
  }

  /// 予算の推定の残り。上限なしなら `nil`
  var remaining: String? {
    guard !summary.isUnlimited else { return nil }
    return amount(summary.estimatedRemaining)
  }

  /// 円に直したレートの説明（例：「1 ドル = 161.05 円（2026/12/4 公表）で計算」）。円の予算でなければ `nil`
  var rateNote: String? {
    guard let yen else { return nil }
    let rate = yen.yenPerDollar.formatted(.number.locale(locale))
    guard let day = yen.publishedOn else { return "1 ドル = \(rate) 円で計算" }
    return "1 ドル = \(rate) 円（\(String(day.year))/\(day.month)/\(day.day) 公表）で計算"
  }

  static func format(_ value: Decimal, code: String, locale: Locale) -> String {
    value.formatted(Decimal.FormatStyle.Currency(code: code, locale: locale))
  }
}
