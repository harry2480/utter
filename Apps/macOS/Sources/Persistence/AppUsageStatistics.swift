import Foundation
import UtterPersistence

extension UsageEventRecorder {
  /// 本番の構成（AI-08）。「統計を記録する」は `UserDefaults.standard` の設定（設定画面と同じ保存先）を記録のたびに読み、
  /// 統計はアプリで1つだけ開くデータベース（辞書・推定費用の累計・入力履歴と同じ接続）に残す。
  /// `calendar` はホームの集計（#313）にも同じ値を渡す（記録と集計で日の区切りを揃える）
  @MainActor
  static func standard(database: AppDatabaseProvider, calendar: Calendar) -> UsageEventRecorder {
    UsageEventRecorder(
      // UserDefaults の読み取りはスレッドを問わない
      isEnabled: { AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled },
      database: { try await database.database() }, calendar: calendar,
      didRecordUnpriced: CloudCostBridge.notifyMonthlyCostChanged)
  }
}
