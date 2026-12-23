import Foundation
import Observation
import UtterCore

/// 統計の画面（macOS の設定の「AIと料金」・iOS の「使用量と費用」）の状態（AI-08, AC-22, #297）。
///
/// 選んだ期間の集計（`UsageStatisticsReport`）と、予算の進みに使う今月の集計を読む。読むだけで、記録・送信はしない
@MainActor
@Observable
public final class UsageStatisticsModel {
  public enum State: Equatable, Sendable {
    case loading
    /// 「統計を記録する」がオフ
    case notRecording
    case recorded(UsageStatisticsReport)
    /// データベースを読めなかった
    case failed
  }

  /// 選んでいる期間。変えたら `reload()` を呼ぶ
  public var period: UsageStatisticsPeriod = .thisMonth
  public private(set) var state: State = .loading
  /// 今月の集計（予算の進みの「内訳に含まれない分」と経過日数に使う）
  public private(set) var thisMonth: UsageStatisticsReport?

  private let load: @MainActor (UsageStatisticsPeriod) async throws -> UsageStatisticsStatus
  /// 読み込みを重ねたとき、最後に始めた読み込みの結果だけを出すための番号
  private var generation = 0

  public init(
    load: @escaping @MainActor (UsageStatisticsPeriod) async throws -> UsageStatisticsStatus
  ) {
    self.load = load
  }

  /// 選んでいる期間の集計を読み直す。読み直す間は前の結果を出したままにする
  public func reload() async {
    generation += 1
    let current = generation
    let period = period
    var next: State
    var thisMonth: UsageStatisticsReport?
    do {
      let status = try await load(period)
      switch status {
      case .notRecording:
        next = .notRecording
      case .recorded(let report):
        next = .recorded(report)
        if period == .thisMonth {
          thisMonth = report
        } else {
          switch try? await load(.thisMonth) {
          case .recorded(let latest)?:
            thisMonth = latest
          case .notRecording?:
            // 読み込みの途中で記録をオフにしたら、オフの状態を出す
            next = .notRecording
          case nil:
            // 今月の分だけ読めなければ、予算の進みを出さないだけにする（選んだ期間の集計は出す）
            break
          }
        }
      }
    } catch {
      next = .failed
    }
    guard current == generation else { return }
    state = next
    self.thisMonth = thisMonth
  }

  /// 今日の日と今月の日数（グレゴリオ暦）。今月の集計がなければ `nil`
  public var thisMonthDays: (dayOfMonth: Int, daysInMonth: Int)? {
    guard case .day(let today)? = thisMonth?.buckets.last?.key,
      let usageMonth = try? UsageMonth(year: today.year, month: today.month)
    else { return nil }
    return (today.day, usageMonth.dayCount)
  }

  /// 予算の進み（`MonthlyBudgetProgress`）に渡す、今月の内訳の合計・今日の日・今月の日数（グレゴリオ暦）。
  /// 今月の集計がない・今月が `month` 月でないときは `nil`
  ///
  /// 年は比べない。予算の月は端末の暦（和暦なら元号の年）で、統計の日はグレゴリオ暦で数えるため、年の数が違いうる
  ///
  /// - Parameter currencyCode: 予算の通貨。ほかの通貨の推定費用は足さない
  public func thisMonthBreakdown(
    currencyCode: String, month: Int
  ) -> (total: Decimal, dayOfMonth: Int, daysInMonth: Int)? {
    guard let thisMonth, case .day(let today)? = thisMonth.buckets.last?.key,
      today.month == month, let days = thisMonthDays
    else { return nil }
    return (thisMonth.costTotals[currencyCode] ?? 0, days.dayOfMonth, days.daysInMonth)
  }
}
