import Foundation
import UtterCore
import UtterPersistence

/// キーボードに出す最近の履歴を App Group に書き出す（iOS-HIST-04, iAC-20, #294）。
///
/// 履歴の保存・削除・全削除・保存期間の変更・オン/オフのたびに `refresh()` を呼ぶ。最新の設定を読み、
/// 「キーボードに履歴を出す」がオン（履歴もオン）なら整形後の文の最新 20 件を書き、オフならファイルを消す。
/// 書き出しは受け付けた順に1つずつ、メインスレッドの外で行う。失敗しても録音・画面には影響させず、本文はログに出さない
@MainActor
public final class KeyboardRecentHistoryPublisher {
  private let loadSettings: @Sendable () -> AppSettings
  private let database: @Sendable () throws -> UtterDatabase
  private let store: KeyboardRecentHistoryStore
  private let now: @Sendable () -> Date
  private var lastWrite: Task<Void, Never>?

  /// - Parameters:
  ///   - loadSettings: 最新の設定を読む（書き出しの中でメインスレッドの外から呼ぶ）
  ///   - database: 履歴のデータベース（記録と画面と同じ接続）
  ///   - store: App Group のファイル
  public init(
    loadSettings: @escaping @Sendable () -> AppSettings,
    database: @escaping @Sendable () throws -> UtterDatabase,
    store: KeyboardRecentHistoryStore,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.loadSettings = loadSettings
    self.database = database
    self.store = store
    self.now = now
  }

  /// 最新の設定と履歴でファイルを書き直す（オフなら消す）。待たずに受け付ける
  public func refresh() {
    let previous = lastWrite
    let loadSettings = loadSettings
    let database = database
    let store = store
    let now = now
    lastWrite = Task {
      await previous?.value
      await Task.detached {
        let settings = loadSettings()
        guard settings.keyboardHistoryEnabled else {
          try? await store.delete()
          return
        }
        // 履歴を読めなければ、古い内容（本体アプリで消した履歴を含みうる）を残さないよう消す
        guard let database = try? database(),
          let history = try? InputHistoryStore(database: database).refinedEntries(
            limit: KeyboardRecentHistory.maximumCount)
        else {
          try? await store.delete()
          return
        }
        let entries = KeyboardRecentHistory.entries(
          from: history, retention: settings.historyRetention, now: now())
        // 書けない（端末のロック中など）ときは、次の書き直しに任せる
        _ = try? await store.replace(entries)
      }.value
    }
  }

  /// 受け付けた書き出しが終わるまで待つ（テストのため）
  public func waitForWrites() async {
    await lastWrite?.value
  }
}
