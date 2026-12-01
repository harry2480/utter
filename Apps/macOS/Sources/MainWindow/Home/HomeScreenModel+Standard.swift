import Foundation
import UtterPersistence

extension HomeScreenModel {
  /// 本番の構成。「統計を記録する」は設定画面と同じ保存先（`UserDefaults.standard`）を読むたびに確かめ、
  /// 記録はアプリで1つだけ開くデータベース（記録の口と同じ接続）からメインスレッドの外で読む
  ///
  /// - Parameter calendar: 記録の口（`UsageEventRecorder.standard`）に渡したのと同じ暦
  static func standard(database: AppDatabaseProvider, calendar: Calendar) -> HomeScreenModel {
    HomeScreenModel(calendar: calendar) {
      let isRecordingEnabled = AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled
      guard isRecordingEnabled else { return .notRecording }
      let store = UsageEventStore(database: try await database.database())
      return try await Task.detached(priority: .userInitiated) {
        try store.homeUsageStatus(
          asOf: Date(), calendar: calendar, isRecordingEnabled: isRecordingEnabled)
      }.value
    }
  }
}
