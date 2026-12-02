import Foundation
import UtterCore

/// キーボードに出す最近の履歴（iOS-HIST-04, iAC-20, #294）。
///
/// 本体アプリが「キーボードに履歴を出す」をオンにしているときだけ、整形後の文の最新 20 件を App Group に書く。
/// 認識したままの文と、整形できなかった履歴は含めない（iOS-IPC-04 の例外は整形後の最新 20 件だけ）。音声・秘密情報は持たない
public struct KeyboardRecentHistory: Codable, Hashable, Sendable {
  /// キーボードに出す件数の上限
  public static let maximumCount = 20

  /// 1件
  public struct Entry: Codable, Hashable, Sendable {
    public let sessionID: SessionID
    /// 履歴の日時
    public let createdAt: Date
    /// 保存期間が過ぎる時刻。無期限なら `nil`
    public let expiresAt: Date?
    /// 整形後の文
    public let text: String

    public init(sessionID: SessionID, createdAt: Date, expiresAt: Date?, text: String) {
      self.sessionID = sessionID
      self.createdAt = createdAt
      self.expiresAt = expiresAt
      self.text = text
    }

    /// `now` の時点で期限を過ぎていないか
    public func isAvailable(at now: Date) -> Bool {
      expiresAt.map { now < $0 } ?? true
    }
  }

  /// 書き換えるたびに増える。保存層の比較交換に使う
  public let revision: UInt64
  /// 新しい順
  public let entries: [Entry]

  public init(revision: UInt64, entries: [Entry]) {
    self.revision = revision
    self.entries = Array(entries.prefix(Self.maximumCount))
  }

  /// `now` の時点で期限を過ぎていない件（新しい順）
  public func availableEntries(at now: Date) -> [Entry] {
    entries.filter { $0.isAvailable(at: now) }.sorted { $0.createdAt > $1.createdAt }
  }

  /// 履歴から、キーボードに出す件を作る（新しい順の最新 20 件）。整形できた履歴だけを使う
  ///
  /// - Parameters:
  ///   - history: 新しい順の履歴
  ///   - retention: 保存期間（期限の計算に使う）
  ///   - now: 書き出す時刻。すでに期限を過ぎた件は含めない
  public static func entries(
    from history: [InputHistoryEntry], retention: InputHistoryRetention, now: Date
  ) -> [Entry] {
    history.lazy
      .filter { $0.refinementOutcome == .refined }
      .map { entry in
        Entry(
          sessionID: entry.sessionID, createdAt: entry.createdAt,
          expiresAt: retention.expiry(of: entry.createdAt),
          text: entry.text)
      }
      .filter { $0.isAvailable(at: now) }
      .prefix(maximumCount)
      .map { $0 }
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには件数だけを出す。
extension KeyboardRecentHistory: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "KeyboardRecentHistory(revision: \(revision), count: \(entries.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["revision": revision, "count": entries.count])
  }
}

extension KeyboardRecentHistory.Entry: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "KeyboardRecentHistory.Entry(createdAt: \(createdAt), length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["createdAt": createdAt, "length": text.count])
  }
}

/// キーボードに出す最近の履歴の App Group のファイル（iOS-HIST-04, #294）。
///
/// 書くのは本体アプリだけで、キーボード拡張は `load()` で読むだけ（書き換え・削除しない）。
/// 書き込みは、プロセス間で共有するファイルロックの中で保存済みの `revision` を照合してから（比較交換）、
/// アトミックに最初のロック解除までの保護で書く
public actor KeyboardRecentHistoryStore {
  private let directory: URL
  private let fileProtection: SharedResultFileProtection

  /// App Group のディレクトリを使う。コンテナを取得できなければ `nil`
  public init?(
    groupIdentifier: String,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    guard
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupIdentifier)
    else { return nil }
    self.init(
      directory: url.appendingPathComponent("KeyboardRecentHistory"),
      fileProtection: fileProtection)
  }

  /// 保存先のディレクトリを指定して初期化する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  private var fileURL: URL { directory.appendingPathComponent("history.json") }
  private var lockURL: URL { directory.appendingPathComponent("history.lock") }

  /// 書いてある履歴。なければ `nil`
  /// - Throws: 読めなければ `SharedResultStoreError.fileAccessDenied`、復号できなければ `corruptedResult`
  public func load() throws -> KeyboardRecentHistory? {
    try read()
  }

  /// 件を書き直す。保存済みの `revision` が `expectedRevision` と一致するときだけ、`revision` を1つ進めて書く（比較交換）
  /// - Parameter expectedRevision: 読み込んだときの `revision`。書いたものがなければ `nil`
  /// - Returns: 書いた履歴
  /// - Throws: 一致しなければ `SharedResultStoreError.revisionConflict`
  @discardableResult
  public func replace(
    _ entries: [KeyboardRecentHistory.Entry], expectedRevision: UInt64?
  ) throws -> KeyboardRecentHistory {
    try withFileLock {
      let stored = try? read()
      guard stored?.revision == expectedRevision else {
        throw SharedResultStoreError.revisionConflict
      }
      let history = KeyboardRecentHistory(
        revision: (expectedRevision ?? 0) &+ 1, entries: entries)
      let data = try JSONEncoder().encode(history)
      do {
        try data.write(to: fileURL, options: [.atomic, fileProtection.writingOption])
      } catch let error as CocoaError where error.code == .fileWriteNoPermission {
        throw SharedResultStoreError.fileAccessDenied
      }
      return history
    }
  }

  /// 件を書き直す。ほかの書き込みと競合したら読み直してやり直す（本体アプリの中の書き込みは1つずつ行うため、競合はまれ）
  @discardableResult
  public func replace(_ entries: [KeyboardRecentHistory.Entry]) throws -> KeyboardRecentHistory {
    var lastError: any Error = SharedResultStoreError.revisionConflict
    for _ in 0..<3 {
      let current = (try? read())?.revision
      do {
        return try replace(entries, expectedRevision: current)
      } catch SharedResultStoreError.revisionConflict {
        lastError = SharedResultStoreError.revisionConflict
      }
    }
    throw lastError
  }

  /// ファイルを消す（「キーボードに履歴を出す」・履歴をオフにした）。一度も書いていなければ何もしない（ロックのファイルも作らない）
  public func delete() throws {
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    try withFileLock {
      do {
        try FileManager.default.removeItem(at: fileURL)
      } catch let error as CocoaError where error.code == .fileNoSuchFile {
        return
      } catch let error as CocoaError where error.code == .fileWriteNoPermission {
        throw SharedResultStoreError.fileAccessDenied
      }
    }
  }

  private func read() throws -> KeyboardRecentHistory? {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch let error as CocoaError where error.code == .fileReadNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
    guard let history = try? JSONDecoder().decode(KeyboardRecentHistory.self, from: data) else {
      throw SharedResultStoreError.corruptedResult
    }
    return history
  }

  private func withFileLock<T>(_ body: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // 本文を端末のバックアップに含めない（iOS-HIST-05）。App Group 全体ではなく、この専用のディレクトリだけを除外する
    var excluded = URLResourceValues()
    excluded.isExcludedFromBackup = true
    var directory = directory
    try directory.setResourceValues(excluded)
    let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
    guard descriptor >= 0 else {
      // 端末のロック中（ファイル保護）は EPERM / EACCES になる
      throw errno == EPERM || errno == EACCES
        ? SharedResultStoreError.fileAccessDenied : SharedResultStoreError.lockFailed
    }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else { throw SharedResultStoreError.lockFailed }
    defer { flock(descriptor, LOCK_UN) }
    return try body()
  }
}
