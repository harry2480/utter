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
  /// 使用額が統計の内訳の今月の合計（予算と同じ通貨）より多い分。多くなければ `nil`。
  /// 内訳のほうが多いとき（予算を設定する前の送信が統計にだけ残っている・画面の読み込みの時差など）は、差として意味がないため出さない
  public let unattributed: Decimal?
  /// 月末の見込みの目安（今月の使用額 ÷ 経過日数 × 月の日数）。3日目より前は `nil`
  public let projectedMonthEnd: Decimal?

  /// - Parameters:
  ///   - summary: 今月の推定費用（予算・月の合計・単価表から作ったもの）
  ///   - breakdownTotal: 統計の内訳の今月の合計（予算と同じ通貨の分だけ）
  ///   - dayOfMonth: 今日の日（1〜31）
  ///   - daysInMonth: 今月の日数。統計と同じ暦（グレゴリオ暦）で数えたものを渡す（`summary.month` の年は端末の暦によって元号の年になりうるため）
  public init(
    summary: EstimatedCostSummary, breakdownTotal: Decimal, dayOfMonth: Int, daysInMonth: Int
  ) {
    currency = summary.currency
    limitAmount = summary.limitAmount
    spent = summary.estimatedSpent
    remaining = summary.estimatedRemaining
    let difference = summary.estimatedSpent - breakdownTotal
    unattributed = difference > 0 ? difference : nil
    projectedMonthEnd = Self.projectedMonthEnd(
      spent: summary.estimatedSpent, dayOfMonth: dayOfMonth, daysInMonth: daysInMonth)
  }

  /// 月末の見込みの目安（使用額 ÷ 経過日数 × 月の日数）。3日目より前は `nil`。月の上限を決めていないときの表示にも使う
  public static func projectedMonthEnd(
    spent: Decimal, dayOfMonth: Int, daysInMonth: Int
  ) -> Decimal? {
    let days = max(daysInMonth, 1)
    let elapsed = min(max(dayOfMonth, 1), days)
    return elapsed >= projectionStartDay ? spent / Decimal(elapsed) * Decimal(days) : nil
  }
}
