import Foundation
import Observation
import UtterPersistence

/// 「使用量」タブの、音声入力の文字数の日ごとの推移と過去30日の合計（AI-08, #298）。
///
/// 集計は macOS のホーム（#313）と同じ `UsageEventStore.homeUsageStatus`（#312）を使い、数と日付だけを持つ（本文は持たない）。
/// 読むだけで、記録・送信はしない
@MainActor
@Observable
public final class DailyCharacterCountsModel {
  public enum State: Equatable, Sendable {
    case loading
    /// 「統計を記録する」がオフ
    case notRecording
    case recorded(HomeUsageSummary)
    /// データベースを読めなかった
    case failed
  }

  public private(set) var state: State = .loading

  private let load: @MainActor () async throws -> HomeUsageStatus
  /// 読み込みを重ねたとき、最後に始めた読み込みの結果だけを出すための番号
  private var generation = 0

  public init(load: @escaping @MainActor () async throws -> HomeUsageStatus) {
    self.load = load
  }

  /// 読み直す。読み直す間は前の結果を出したままにする
  public func reload() async {
    generation += 1
    let current = generation
    let next: State
    do {
      switch try await load() {
      case .notRecording: next = .notRecording
      case .recorded(let summary): next = .recorded(summary)
      }
    } catch {
      next = .failed
    }
    guard current == generation else { return }
    state = next
  }

  /// 本番の構成。「統計を記録する」は設定画面と同じ保存先（`UserDefaults.standard`）を読むたびに確かめ、
  /// 記録は記録の口と同じ接続からメインスレッドの外で読む
  ///
  /// - Parameters:
  ///   - database: 統計のデータベース（記録の口と同じ接続）
  ///   - calendar: 記録の口（`UsageEventRecorder`）に渡したのと同じ暦
  public static func standard(
    database: @escaping @Sendable () throws -> UtterDatabase, calendar: Calendar
  ) -> DailyCharacterCountsModel {
    DailyCharacterCountsModel {
      let isRecordingEnabled = AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled
      guard isRecordingEnabled else { return .notRecording }
      return try await Task.detached(priority: .userInitiated) {
        try UsageEventStore(database: try database()).homeUsageStatus(
          asOf: Date(), calendar: calendar, isRecordingEnabled: isRecordingEnabled)
      }.value
    }
  }
}
