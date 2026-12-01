import Foundation
import UtterCore

/// 使用量と費用の統計の記録の口の本番の実装（AI-08）。
///
/// - 「統計を記録する」（`AppSettings.usageStatisticsEnabled`、既定はオン）がオフの間は、データベースも開かずに何もしない
/// - 記録の前に、13 か月より古い記録を消す（`UsageEventStore.removeExpired`）。起動時は `removeExpired()` を呼ぶ
/// - データベースの読み書きはメインスレッドの外で行う。失敗してもエラーを返さず、ログにも出さない（統計のためにセッションを止めない）
/// - データベースはアプリの共有の接続（辞書・推定費用の累計と同じもの）を渡す。同じファイルを別の接続で開かない
/// - 外部へは何も送らない
public struct UsageEventRecorder: UsageEventRecording {
  private let isEnabled: @Sendable () -> Bool
  private let database: @Sendable () async throws -> UtterDatabase
  private let calendar: Calendar
  private let now: @Sendable () -> Date

  /// - Parameters:
  ///   - isEnabled: 最新の「統計を記録する」の設定。記録のたびに呼ぶ
  ///   - database: 統計を保存するデータベース
  ///   - calendar: 日・月の区切りに使う暦。予算の月の判定と同じもの（端末の暦とタイムゾーン）を渡す
  ///   - now: 実時刻（古い記録を消す基準）
  public init(
    isEnabled: @escaping @Sendable () -> Bool,
    database: @escaping @Sendable () async throws -> UtterDatabase,
    calendar: Calendar = .current,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.isEnabled = isEnabled
    self.database = database
    self.calendar = calendar
    self.now = now
  }

  public func record(_ event: UsageEvent) async {
    guard isEnabled(), let database = try? await database() else { return }
    let store = UsageEventStore(database: database)
    let calendar = calendar
    let date = now()
    let isEnabled = isEnabled
    await Task.detached {
      try? store.removeExpired(asOf: date, calendar: calendar)
      // データベースを開くのを待つ間に「記録しない」へ変わっていたら記録しない
      guard isEnabled() else { return }
      try? store.record(event, calendar: calendar)
    }.value
  }

  /// 13 か月より古い記録を消す。起動時に呼ぶ。記録しない設定でも、残っている古い記録は消す
  public func removeExpired() async {
    guard let database = try? await database() else { return }
    let store = UsageEventStore(database: database)
    let calendar = calendar
    let date = now()
    await Task.detached {
      try? store.removeExpired(asOf: date, calendar: calendar)
    }.value
  }

  /// 統計をすべて消す（「統計を消す」）。予算の判定に使う月の合計は消さない。消せなければ `false`
  public func removeAll() async -> Bool {
    guard let database = try? await database() else { return false }
    let store = UsageEventStore(database: database)
    return await Task.detached { () -> Bool in
      do {
        try store.removeAll()
        return true
      } catch {
        return false
      }
    }.value
  }
}
