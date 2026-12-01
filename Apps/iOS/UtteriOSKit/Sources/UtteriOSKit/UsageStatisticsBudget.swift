import Foundation
import UtterAI
import UtterPersistence

extension UsageStatisticsModel {
  /// 「使用量と費用」の今月の予算の進み（#297）。予算・単価表がそろって今月の推定費用を出せるときだけ
  public func budgetProgress(cost: RefinementSettingsModel.CostState) -> MonthlyBudgetProgress? {
    guard case .summary(let summary) = cost,
      let breakdown = thisMonthBreakdown(
        currencyCode: summary.currency.code, month: summary.month.month)
    else { return nil }
    return MonthlyBudgetProgress(
      summary: summary, breakdownTotal: breakdown.total, dayOfMonth: breakdown.dayOfMonth,
      daysInMonth: breakdown.daysInMonth)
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
