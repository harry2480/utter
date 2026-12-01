import Foundation
import GRDB
import Synchronization
import Testing
import UtterCore

@testable import UtterPersistence

/// iOS の入力履歴の保存・検索・保存期間・全削除の世代と、macOS の既存の履歴を読めること（iOS-HIST-01〜03・05, iAC-19）。
struct InputHistoryRecordAndSearchTests {
  private let temporary = TemporaryDirectory()
  private let database: UtterDatabase
  private let store: InputHistoryStore
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    database = try UtterDatabase.open(at: temporary.url.appendingPathComponent("history.sqlite"))
    store = InputHistoryStore(database: database)
  }

  private var directory: URL { temporary.url }

  /// iOS の形で保存する
  @discardableResult
  private func save(
    _ text: String, raw: String? = nil, outcome: InputHistoryRefinementOutcome = .refined,
    session: SessionID = SessionID(), after seconds: TimeInterval = 0, enabled: Bool = true,
    generation: InputHistoryRemovalGate.Generation? = nil
  ) throws -> InputHistorySkipReason? {
    try store.record(
      text, rawText: raw, refinementOutcome: outcome, session: session,
      at: createdAt.addingTimeInterval(seconds),
      generation: generation ?? store.removalGate.current,
      historyEnabled: { enabled })
  }

  // MARK: 保存

  @Test("iOS-HIST-02: 整形後の文・認識したままの文・日時・整形の結果の区分を保存する")
  func savesRefinedAndRawText() throws {
    let session = SessionID()
    #expect(try save("明日の会議は10時からです。", raw: "えーと明日の会議は10時からです", session: session) == nil)

    let entries = try store.entries()
    #expect(
      entries == [
        InputHistoryEntry(
          sessionID: session, text: "明日の会議は10時からです。", createdAt: createdAt,
          rawText: "えーと明日の会議は10時からです", refinementOutcome: .refined)
      ])
  }

  @Test("iOS-HIST-02: 整形できなかったときは、認識したままの文だけを残す")
  func savesOnlyRawTextWhenNotRefined() throws {
    try save("えーと明日の会議", raw: "使わない文", outcome: .notRefined)

    let entry = try #require(try store.entries().first)
    #expect(entry.text == "えーと明日の会議")
    #expect(entry.rawText == nil)
    #expect(entry.refinementOutcome == .notRefined)
  }

  @Test("iOS-HIST-01: 履歴が無効なら保存しない。設定は書き込みの中で読む")
  func doesNotSaveWhenDisabled() throws {
    #expect(try save("本文", enabled: false) == .disabled)
    #expect(try store.entries().isEmpty)
  }

  @Test("iOS-HIST-03: 全削除の後は、全削除より前に確保した結果を保存しない")
  func doesNotSaveAfterRemovingAll() throws {
    try save("消える前の文")
    let securedBeforeRemoval = store.removalGate.current

    try store.removeAll()

    #expect(try save("確保した後に全削除した文", generation: securedBeforeRemoval) == .removedAll)
    #expect(try store.entries().isEmpty)
    // 全削除の後に確保した結果は保存する
    #expect(try save("全削除の後の文") == nil)
    #expect(try store.entries().map(\.text) == ["全削除の後の文"])
  }

  @Test("iOS-HIST-03: 全削除の世代は書き込みの中で確かめ、書き込み待ちの間に全削除したら保存しない")
  func checksRemovalGenerationInsideWrite() async throws {
    let generation = store.removalGate.current
    let store = store
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let writer = database.writer
    // 塞ぐ書き込みと保存は専用のスレッドで動かす（スレッドプールを塞ぐと、コアの少ない機械で詰まる）
    let blocking = Self.onThread {
      try writer.write { _ in
        entered.signal()
        release.wait()
      }
    }
    await Self.wait(for: entered)
    // 書き込みを塞いでいる間に保存を始め、その後に全削除を受け付ける（世代を進める）
    let saving = Self.onThread { [createdAt] in
      try store.record(
        "書き込み待ちの文", rawText: nil, refinementOutcome: .refined, session: SessionID(),
        at: createdAt, generation: generation, historyEnabled: { true })
    }
    store.removalGate.advance()
    release.signal()
    try await blocking.result()

    #expect(try await saving.result() == .removedAll)
    #expect(try store.entries().isEmpty)
  }

  @Test("iOS-HIST-01: 書き込み待ちの間に履歴をオフにしたら保存しない")
  func readsEnabledSettingInsideWrite() async throws {
    let enabled = SendableFlag(true)
    let store = store
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let writer = database.writer
    // 塞ぐ書き込みと保存は専用のスレッドで動かす（スレッドプールを塞ぐと、コアの少ない機械で詰まる）
    let blocking = Self.onThread {
      try writer.write { _ in
        entered.signal()
        release.wait()
      }
    }
    await Self.wait(for: entered)
    let generation = store.removalGate.current
    let saving = Self.onThread { [createdAt] in
      try store.record(
        "書き込み待ちの文", rawText: "生の文", refinementOutcome: .refined, session: SessionID(),
        at: createdAt, generation: generation, historyEnabled: { enabled.value })
    }
    enabled.value = false
    release.signal()
    try await blocking.result()

    #expect(try await saving.result() == .disabled)
    #expect(try store.entries().isEmpty)
  }

  // MARK: 検索

  @Test("iOS-HIST-03: 整形後の文と認識したままの文の部分一致で探し、新しい順に返す")
  func searchesRefinedAndRawText() throws {
    try save("明日の会議は10時です。", raw: "えーと明日の会議は10時です", after: 0)
    try save("買い物リスト", raw: "かいものりすと", after: 1)
    try save("会議室を予約", raw: nil, outcome: .notRefined, after: 2)
    try save("予定なし", raw: "えーと会議", after: 3)

    #expect(try store.entries(matching: "会議").map(\.text) == ["予定なし", "会議室を予約", "明日の会議は10時です。"])
    #expect(try store.entries(matching: "えーと").map(\.text) == ["予定なし", "明日の会議は10時です。"])
    #expect(try store.entries(matching: "  ").count == 4)
    #expect(try store.entries(matching: nil).count == 4)
    #expect(try store.entries(matching: "存在しない").isEmpty)
  }

  @Test("iOS-HIST-03: 検索語の % と _ と \\ は文字どおりに探す（エスケープする）")
  func escapesLikeWildcards() throws {
    try save("進捗は50%です", raw: "しんちょくは50パーセント")
    try save("進捗は500です", raw: "しんちょく")
    try save("file_name を開く", raw: "ファイル")
    try save("fileXname を開く", raw: "ファイル")
    try save("C:\\temp を開く", raw: "パス")
    try save("C:temp を開く", raw: "パス")

    #expect(try store.entries(matching: "50%").map(\.text) == ["進捗は50%です"])
    #expect(try store.entries(matching: "%").map(\.text) == ["進捗は50%です"])
    #expect(try store.entries(matching: "file_name").map(\.text) == ["file_name を開く"])
    #expect(try store.entries(matching: "_").map(\.text) == ["file_name を開く"])
    #expect(try store.entries(matching: "C:\\temp").map(\.text) == ["C:\\temp を開く"])
  }

  @Test("iOS-HIST-03: LIKE のエスケープは特殊文字の前に \\ を置く")
  func escapedForLike() {
    #expect(InputHistoryStore.escapedForLike("a%b_c\\d") == "a\\%b\\_c\\\\d")
    #expect(InputHistoryStore.escapedForLike("会議") == "会議")
    // 結合文字が続いて1つの Character になっても、特殊文字の前に \ を置く
    #expect(
      InputHistoryStore.escapedForLike("%\u{0301}_\u{0301}").unicodeScalars.map(\.value)
        == [0x5C, 0x25, 0x301, 0x5C, 0x5F, 0x301])
  }

  @Test("iOS-HIST-03: 結合文字が続く % も文字どおりに探し、ほかの履歴に当てはまらない")
  func escapesWildcardFollowedByCombiningMark() throws {
    try save("a\u{0301} を足す", raw: "あ")

    #expect(try store.entries(matching: "%\u{0301}").isEmpty)
  }

  // MARK: 保存期間

  @Test("iOS-HIST-03: 保存期間を過ぎた履歴を消し、期間内の履歴は残す")
  func removesExpiredEntries() throws {
    let day: TimeInterval = 24 * 60 * 60
    try save("40日前", after: -40 * day)
    try save("31日前", after: -31 * day)
    try save("29日前", after: -29 * day)
    try save("今日", after: 0)

    let cutoff = try #require(InputHistoryRetention.thirtyDays.cutoff(at: createdAt))
    #expect(try store.removeEntries(createdBefore: cutoff) == 2)
    #expect(try store.entries().map(\.text) == ["今日", "29日前"])
  }

  @Test("iOS-HIST-03: 保存期間のちょうど境目（境目と同じ時刻）の履歴は残し、それより前だけを消す")
  func keepsEntryAtCutoff() throws {
    let cutoff = try #require(InputHistoryRetention.sevenDays.cutoff(at: createdAt))
    let seconds = cutoff.timeIntervalSince(createdAt)
    try save("境目より1秒前", after: seconds - 1)
    try save("ちょうど境目", after: seconds)

    #expect(try store.removeEntries(createdBefore: cutoff) == 1)
    #expect(try store.entries().map(\.text) == ["ちょうど境目"])
  }

  @Test("iOS-HIST-03: 保存期間は7日・30日・90日・無期限で、無期限は消す境目を持たない")
  func retentionCutoffs() {
    let day: TimeInterval = 24 * 60 * 60
    #expect(InputHistoryRetention.sevenDays.cutoff(at: createdAt) == createdAt - 7 * day)
    #expect(InputHistoryRetention.thirtyDays.cutoff(at: createdAt) == createdAt - 30 * day)
    #expect(InputHistoryRetention.ninetyDays.cutoff(at: createdAt) == createdAt - 90 * day)
    #expect(InputHistoryRetention.unlimited.cutoff(at: createdAt) == nil)
    #expect(InputHistoryRetention.default == .thirtyDays)
  }

  // MARK: 本文を出さない

  @Test("iOS-HIST-05: 履歴の文字列表現とリフレクションに本文を出さない")
  func doesNotExposeText() throws {
    try save("秘密の会議の内容", raw: "ひみつのかいぎ")
    let entry = try #require(try store.entries().first)

    let rendered = [
      entry.description, String(reflecting: entry), "\(entry)", String(describing: [entry]),
    ]
    for text in rendered {
      #expect(!text.contains("秘密"))
      #expect(!text.contains("ひみつ"))
    }
  }

  // MARK: macOS の既存の履歴

  @Test("7章, iOS-HIST-02: v3 までで保存した macOS の履歴は、v4 の移行の後もそのまま読め、新しい列は NULL")
  func readsHistorySavedBeforeVersion4() throws {
    let url = directory.appendingPathComponent("macos.sqlite")
    let session = SessionID()
    do {
      let queue = try DatabaseQueue(path: url.path)
      try UtterDatabase.migrator.migrate(queue, upTo: "v3")
      try queue.write { db in
        try db.execute(
          sql: "INSERT INTO inputHistory (sessionID, text, createdAt) VALUES (?, ?, ?)",
          arguments: [session.rawValue.uuidString, "以前の履歴", createdAt.timeIntervalSince1970])
      }
    }

    let reopened = InputHistoryStore(database: try UtterDatabase.open(at: url))

    #expect(
      try reopened.entries() == [
        InputHistoryEntry(sessionID: session, text: "以前の履歴", createdAt: createdAt)
      ])
    #expect(try reopened.entries(matching: "以前").count == 1)
    // macOS の保存の形は今までどおり、新しい列を NULL のまま書く
    let allowed = SensitiveInputPolicy().decide(
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))
    try reopened.record(
      "macOS の新しい履歴", session: SessionID(), at: createdAt.addingTimeInterval(1),
      historyEnabled: { true }, sensitivity: { allowed })
    let newest = try #require(try reopened.entries().first)
    #expect(newest.text == "macOS の新しい履歴")
    #expect(newest.rawText == nil)
    #expect(newest.refinementOutcome == nil)
  }

  /// 合図を専用のスレッドで待つ（スレッドプールを止めない）
  private static func wait(for semaphore: DispatchSemaphore) async {
    await withCheckedContinuation { continuation in
      Thread.detachNewThread {
        semaphore.wait()
        continuation.resume()
      }
    }
  }

  /// 処理を専用のスレッドで始め、結果を後で受け取る（待つ処理でスレッドプールを塞がない）
  private static func onThread<Value: Sendable>(
    _ body: @escaping @Sendable () throws -> Value
  ) -> ThreadResult<Value> {
    let result = ThreadResult<Value>()
    Thread.detachNewThread {
      result.finish(Result { try body() })
    }
    return result
  }
}

/// 専用のスレッドで動かした処理の結果
private final class ThreadResult<Value: Sendable>: Sendable {
  private let done = DispatchSemaphore(value: 0)
  private let storage = Mutex<Result<Value, any Error>?>(nil)

  func finish(_ result: Result<Value, any Error>) {
    storage.withLock { $0 = result }
    done.signal()
  }

  /// 終わるまで専用のスレッドで待ち、結果を返す
  func result() async throws -> Value {
    let done = done
    await withCheckedContinuation { continuation in
      Thread.detachNewThread {
        done.wait()
        continuation.resume()
      }
    }
    let finished = try #require(storage.withLock { $0 })
    return try finished.get()
  }
}

/// スレッドをまたいで読み書きする真偽値
private final class SendableFlag: Sendable {
  private let storage: Mutex<Bool>

  init(_ value: Bool) {
    storage = Mutex(value)
  }

  var value: Bool {
    get { storage.withLock { $0 } }
    set { storage.withLock { $0 = newValue } }
  }
}
