import Foundation
import Observation
import UtterAI
import UtterCore
import UtterPersistence

/// 設定の「使用量」タブの状態（AI-08, AC-22, #297）。
///
/// 選んだ期間の集計（`UsageStatisticsReport`）と、予算の進みに使う今月の集計を読む。読むだけで、記録・送信はしない
@MainActor
@Observable
final class UsageStatisticsModel {
  enum State: Equatable {
    case loading
    /// 「統計を記録する」がオフ
    case notRecording
    case recorded(UsageStatisticsReport)
    /// データベースを読めなかった
    case failed
  }

  /// 選んでいる期間。変えたら `reload()` を呼ぶ
  var period: UsageStatisticsPeriod = .thisMonth
  private(set) var state: State = .loading
  /// 今月の集計（予算の進みの「内訳に含まれない分」と経過日数に使う）
  private(set) var thisMonth: UsageStatisticsReport?

  private let load: @MainActor (UsageStatisticsPeriod) async throws -> UsageStatisticsStatus
  /// 読み込みを重ねたとき、最後に始めた読み込みの結果だけを出すための番号
  private var generation = 0

  init(load: @escaping @MainActor (UsageStatisticsPeriod) async throws -> UsageStatisticsStatus) {
    self.load = load
  }

  /// 選んでいる期間の集計を読み直す。読み直す間は前の結果を出したままにする
  func reload() async {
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
        } else if case .recorded(let current) = try await load(.thisMonth) {
          thisMonth = current
        }
      }
    } catch {
      next = .failed
    }
    guard current == generation else { return }
    state = next
    self.thisMonth = thisMonth
  }

  /// 今月の予算の進み。予算・単価表がそろって今月の推定費用を出せるときだけ
  func budgetProgress(summary: EstimatedCostSummary?) -> MonthlyBudgetProgress? {
    guard let summary, let thisMonth,
      case .day(let today)? = thisMonth.buckets.last?.key,
      today.year == summary.month.year, today.month == summary.month.month
    else { return nil }
    return MonthlyBudgetProgress(
      summary: summary, breakdownTotal: thisMonth.costTotals[summary.currency.code] ?? 0,
      dayOfMonth: today.day)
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
