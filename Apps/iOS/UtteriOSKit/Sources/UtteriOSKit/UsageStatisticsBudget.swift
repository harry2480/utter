import Foundation
import UtterAI
import UtterPersistence

extension UsageStatisticsModel {
  /// 「使用量」の今月の予算の進み（#297）。予算・単価表がそろって今月の推定費用を出せるときだけ
  public func budgetProgress(cost: RefinementSettingsModel.CostState) -> MonthlyBudgetProgress? {
    guard case .summary(let summary) = cost,
      let breakdown = thisMonthBreakdown(
        currencyCode: summary.currency.code, month: summary.month.month)
    else { return nil }
    return MonthlyBudgetProgress(
      summary: summary, breakdownTotal: breakdown.total, dayOfMonth: breakdown.dayOfMonth,
      daysInMonth: breakdown.daysInMonth)
  }

  /// 「料金」に出す、選んだ期間の金額（AI-05, AI-08）。月の上限を決めていなくても出す。
  ///
  /// 今月で、上限の通貨の推定費用を出せるときは、統計の合計と、上限の判定に使う今月の合計の大きいほうを出す。
  /// 統計を消すと前者だけが減り、上限を決める前に使った分は後者に入らないため。
  /// 両方に入った分を見分けられないので足さない。どちらかにしかない分があると少なく出ることを、画面に書く
  public func costOverview(
    _ report: UsageStatisticsReport, progress: MonthlyBudgetProgress?
  ) -> UsageCostOverview {
    var totals = report.costTotals
    guard report.period == .thisMonth else {
      return UsageCostOverview(spent: totals, projectedMonthEnd: nil)
    }
    if let progress, progress.spent > 0 {
      let code = progress.currency.code
      totals[code] = max(totals[code] ?? 0, progress.spent)
    }
    let projected = thisMonthDays.map { days in
      totals.compactMapValues {
        MonthlyBudgetProgress.projectedMonthEnd(
          spent: $0, dayOfMonth: days.dayOfMonth, daysInMonth: days.daysInMonth)
      }
    }
    return UsageCostOverview(spent: totals, projectedMonthEnd: projected)
  }

  /// 本番の構成。「統計を記録する」は設定画面と同じ保存先（`UserDefaults.standard`）を読むたびに確かめ、
  /// 記録は記録の口と同じ接続からメインスレッドの外で読む
  ///
  /// - Parameters:
  ///   - database: 統計のデータベース（記録の口と同じ接続）
  ///   - calendar: 記録の口（`UsageEventRecorder`）に渡したのと同じ暦
  public static func standard(
    database: @escaping @Sendable () throws -> UtterDatabase, calendar: Calendar
  ) -> UsageStatisticsModel {
    UsageStatisticsModel { period in
      let isRecordingEnabled = AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled
      guard isRecordingEnabled else { return .notRecording }
      return try await Task.detached(priority: .userInitiated) {
        try UsageEventStore(database: try database()).usageStatisticsStatus(
          period: period, asOf: Date(), calendar: calendar,
          isRecordingEnabled: isRecordingEnabled)
      }.value
    }
  }
}

/// 使用量の画面の「料金」に出す金額。通貨コードごとに分け、通貨が違う金額は足し合わせない。すべて推定値で、請求額ではない
public struct UsageCostOverview: Hashable, Sendable {
  /// 選んだ期間に使った金額
  public let spent: [String: Decimal]
  /// 月末の見込み。今月のほかの期間では `nil`、3日目より前は空
  public let projectedMonthEnd: [String: Decimal]?
}
