import Foundation

/// 統計の画面に出す今月の予算の進み（AI-04, AI-05, AI-08, AC-22, #297）。
///
/// 使用額は予算の判定と同じ月の合計（`monthlyUsage`・`EstimatedCostSummary.estimatedSpent`）で、統計の内訳の合計ではない。
/// 2つが違うとき（統計を消した・記録しない間に送った・統計の記録に失敗したなど）は、差を「内訳に含まれない分」として出す。
/// すべて**推定値**で、請求額ではない
public struct MonthlyBudgetProgress: Hashable, Sendable {
  /// 月末の見込みを出し始める日（今月の経過日数）
  public static let projectionStartDay = 3

  public let currency: CostCurrency
  public let limitAmount: Decimal
  /// 今月の使用額（予算の判定と同じ月の合計）
  public let spent: Decimal
  /// 上限から使用額と予約中の額を引いた残り（負にしない）
  public let remaining: Decimal
  /// 使用額と、統計の内訳の今月の合計（予算と同じ通貨）の差。同じなら `nil`
  public let unattributed: Decimal?
  /// 月末の見込みの目安（今月の使用額 ÷ 経過日数 × 月の日数）。3日目より前は `nil`
  public let projectedMonthEnd: Decimal?

  /// - Parameters:
  ///   - summary: 今月の推定費用（予算・月の合計・単価表から作ったもの）
  ///   - breakdownTotal: 統計の内訳の今月の合計（予算と同じ通貨の分だけ）
  ///   - dayOfMonth: 今日の日（1〜31）。`summary.month` の日として扱う
  public init(summary: EstimatedCostSummary, breakdownTotal: Decimal, dayOfMonth: Int) {
    currency = summary.currency
    limitAmount = summary.limitAmount
    spent = summary.estimatedSpent
    remaining = summary.estimatedRemaining
    let difference = summary.estimatedSpent - breakdownTotal
    unattributed = difference == 0 ? nil : difference
    let days = Self.dayCount(year: summary.month.year, month: summary.month.month)
    let elapsed = min(max(dayOfMonth, 1), days)
    projectedMonthEnd =
      elapsed >= Self.projectionStartDay
      ? summary.estimatedSpent / Decimal(elapsed) * Decimal(days) : nil
  }

  /// 月の日数（グレゴリオ暦）
  static func dayCount(year: Int, month: Int) -> Int {
    switch month {
    case 2:
      let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
      return leap ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }
}
