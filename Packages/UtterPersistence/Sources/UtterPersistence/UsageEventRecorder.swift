import Foundation
import UtterCore

/// 使用量と費用の統計の記録の口の本番の実装（AI-08）。
///
/// - `record` は呼び出し側を待たせずに受け取り、内部の待ち行列（1つの作業で順に処理する）でメインスレッドの外から書く。
///   古い記録の削除（`removeExpired`）・全削除（`removeAll`）も同じ待ち行列に積むため、記録との順序が入れ替わらない
/// - 「統計を記録する」（`AppSettings.usageStatisticsEnabled`、既定はオン）がオフの間は、受け取った時点でも書く直前でも確かめて記録しない。
///   受け取った時点でオフならデータベースも開かない
/// - 記録の前に、13 か月より古い記録を消す（`UsageEventStore.removeExpired`）。起動時は `removeExpired()` を呼ぶ
/// - 失敗してもエラーを返さず、ログにも出さない（統計のためにセッションを止めない）
/// - データベースはアプリの共有の接続（辞書・推定費用の累計と同じもの）を渡す。同じファイルを別の接続で開かない
/// - 外部へは何も送らない
public final class UsageEventRecorder: UsageEventRecording {
  /// 待ち行列に積む仕事
  private enum Job: Sendable {
    case record(UsageEvent)
    case removeExpired
    case removeAll(CheckedContinuation<Bool, Never>)
    case flush(CheckedContinuation<Void, Never>)
  }

  private let isEnabled: @Sendable () -> Bool
  private let jobs: AsyncStream<Job>.Continuation

  /// - Parameters:
  ///   - isEnabled: 最新の「統計を記録する」の設定。受け取ったときと書く直前に呼ぶ
  ///   - database: 統計を保存するデータベース
  ///   - calendar: 日・月の区切りに使う暦。予算の月の判定と同じもの（端末の暦とタイムゾーン）を渡す
  ///   - now: 実時刻（古い記録を消す基準）
  ///   - didRecordUnpriced: 単価がなく推定費用を出せない送信を書いた後に呼ぶ（`UsageStatisticsReport.isUnpriced`）。
  ///     この送信は月の累計に足されず、累計の側からは画面に知らせられないため
  public init(
    isEnabled: @escaping @Sendable () -> Bool,
    database: @escaping @Sendable () async throws -> UtterDatabase,
    calendar: Calendar = .current,
    now: @escaping @Sendable () -> Date = { Date() },
    didRecordUnpriced: @escaping @Sendable () -> Void = {}
  ) {
    self.isEnabled = isEnabled
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
    jobs = continuation
    // self を捕まえないため、作業は渡した値だけで動く。この記録の口が解放されたら待ち行列を閉じて終える
    Task.detached(priority: .utility) {
      for await job in stream {
        await Self.run(
          job, isEnabled: isEnabled, database: database, calendar: calendar, now: now,
          didRecordUnpriced: didRecordUnpriced)
      }
    }
  }

  deinit {
    jobs.finish()
  }

  public func record(_ event: UsageEvent) {
    guard isEnabled() else { return }
    jobs.yield(.record(event))
  }

  /// 13 か月より古い記録を消す（待ち行列に積むだけで待たない）。起動時に呼ぶ。記録しない設定でも、残っている古い記録は消す
  public func removeExpired() {
    jobs.yield(.removeExpired)
  }

  /// 統計をすべて消す（「統計を消す」）。それまでに受け取った記録を書いた後に消す。
  /// 予算の判定に使う月の合計は消さない。消せなければ `false`
  public func removeAll() async -> Bool {
    await withCheckedContinuation { continuation in
      if case .terminated = jobs.yield(.removeAll(continuation)) {
        continuation.resume(returning: false)
      }
    }
  }

  /// それまでに積んだ仕事が終わるまで待つ（テストで書き終わりを待つため）
  public func flush() async {
    await withCheckedContinuation { continuation in
      if case .terminated = jobs.yield(.flush(continuation)) {
        continuation.resume()
      }
    }
  }

  private static func run(
    _ job: Job, isEnabled: @Sendable () -> Bool,
    database: @Sendable () async throws -> UtterDatabase, calendar: Calendar,
    now: @Sendable () -> Date, didRecordUnpriced: @Sendable () -> Void
  ) async {
    switch job {
    case .flush(let continuation):
      continuation.resume()
    case .removeExpired:
      guard let opened = try? await database() else { return }
      try? UsageEventStore(database: opened).removeExpired(asOf: now(), calendar: calendar)
    case .record(let event):
      guard let opened = try? await database() else { return }
      let store = UsageEventStore(database: opened)
      try? store.removeExpired(asOf: now(), calendar: calendar)
      // データベースを開くのを待つ間に「記録しない」へ変わっていたら記録しない
      guard isEnabled() else { return }
      guard (try? store.record(event, calendar: calendar)) != nil else { return }
      if UsageStatisticsReport.isUnpriced(event) { didRecordUnpriced() }
    case .removeAll(let continuation):
      guard let opened = try? await database() else {
        continuation.resume(returning: false)
        return
      }
      do {
        try UsageEventStore(database: opened).removeAll()
        continuation.resume(returning: true)
      } catch {
        continuation.resume(returning: false)
      }
    }
  }
}
