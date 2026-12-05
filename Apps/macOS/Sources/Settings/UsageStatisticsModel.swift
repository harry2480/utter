import Foundation
import UtterAI
import UtterPersistence

extension UsageStatisticsModel {
  /// 今月の予算の進み（#297）。予算・単価表がそろって今月の推定費用を出せるときだけ
  func budgetProgress(summary: EstimatedCostSummary?) -> MonthlyBudgetProgress? {
    // 上限なし（月次予算が未設定）なら、上限に対する進みはない
    guard let summary, !summary.isUnlimited,
      let breakdown = thisMonthBreakdown(
        currencyCode: summary.currency.code, month: summary.month.month)
    else { return nil }
    return MonthlyBudgetProgress(
      summary: summary, breakdownTotal: breakdown.total, dayOfMonth: breakdown.dayOfMonth,
      daysInMonth: breakdown.daysInMonth)
  }
}

extension UsageStatisticsModel {
  /// 本番の構成。「統計を記録する」は設定画面と同じ保存先（`UserDefaults.standard`）を読むたびに確かめ、
  /// 記録はアプリで1つだけ開くデータベース（記録の口と同じ接続）からメインスレッドの外で読む
  ///
  /// - Parameter calendar: 記録の口（`UsageEventRecorder.standard`）に渡したのと同じ暦
  static func standard(
    openDatabase: @escaping @MainActor () async throws -> UtterDatabase, calendar: Calendar
  ) -> UsageStatisticsModel {
    UsageStatisticsModel { period in
      let isRecordingEnabled = AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled
      guard isRecordingEnabled else { return .notRecording }
      let store = UsageEventStore(database: try await openDatabase())
      return try await Task.detached(priority: .userInitiated) {
        try store.usageStatisticsStatus(
          period: period, asOf: Date(), calendar: calendar,
          isRecordingEnabled: isRecordingEnabled)
      }.value
    }
  }
}
