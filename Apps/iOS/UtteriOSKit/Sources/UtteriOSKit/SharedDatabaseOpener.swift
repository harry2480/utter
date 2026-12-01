import Foundation
import Synchronization
import UtterPersistence

/// 本体アプリのデータベース（推定費用の累計・使用量と費用の統計）を1つだけ開いて共有する（AI-05, AI-08）。
///
/// 起動時には開かず、最初に求められたときに開く。開けなければ次に求められたときに開き直す。
/// 予算の記録・推定費用の表示・統計の記録はどれもこれを使い、同じファイルを別の接続で開かない（macOS の `AppDatabaseProvider` と同じ規約）。
/// 開く処理はディスクを読むため、メインスレッドの外で呼ぶ。
public final class SharedDatabaseOpener: Sendable {
  private let url: URL
  private let opened = Mutex<UtterDatabase?>(nil)

  public init(url: URL) {
    self.url = url
  }

  /// 開いたデータベース。まだ開いていなければ開く
  public func database() throws -> UtterDatabase {
    try opened.withLock { current in
      if let current { return current }
      let database = try UtterDatabase.open(at: url)
      current = database
      return database
    }
  }
}
