import Foundation
import GRDB
import Synchronization
import UtterCore

/// 入力履歴の保存層（7章, AC-12, iOS-HIST-01〜03・05）。
///
/// 入力履歴は初期無効のオプトインで、設定（`AppSettings.historyEnabled`）が有効で、かつ保存の直前の入力先が
/// 機密入力でない（`SensitiveInputDecision.allowsHistory`）ときだけ保存する。どちらも省略できないよう、
/// `record` の引数に既定値を持たせない。1つのセッションにつき1件で、同じセッションを保存し直すと置き換える。
///
/// 履歴を無効にするときは、設定を先に無効にしてから `removeAll()` を呼ぶ。`record` は設定を書き込みの中で読むため、
/// 無効にする前に始まった保存も、`removeAll()` より後に書き込まれることはない。
/// 有効のまま全削除したときも、`removeAll()` より前に保存を始めた（`removalGate` の世代が古い）保存は書き込まない。
/// ただしこれは、保存と全削除で同じ `removalGate` を共有したときだけ（iOS の `MainAppInputHistory`）。共有しない
/// （macOS のように保存のたびに作る）ときは、有効のままの全削除と同時に始まった保存が全削除の後に残りうる。
/// 入力先の判定も書き込みの中で行い、書き込み待ちの間に入力先が機密入力へ変わっても保存しない。
/// 削除した本文がデータベースのファイルに残らないよう、`UtterDatabase` は削除した領域を上書きする設定で開く。
///
/// macOS は挿入した本文だけ（`rawText`・`refinementOutcome` は NULL）を、iOS は整形後の文・認識したままの文・
/// 整形の結果の区分を保存する（iOS-HIST-02）。音声は保存しない。
public struct InputHistoryStore: Sendable {
  private let database: UtterDatabase
  /// 全削除の世代。同じ履歴を使う保存と画面で同じものを共有する
  public let removalGate: InputHistoryRemovalGate

  /// - Parameter removalGate: 全削除の世代。保存と全削除で同じものを渡すと、全削除より前に始めた保存を書き込まない。
  ///   既定は、この値（とそのコピー）だけで使う新しい世代
  public init(
    database: UtterDatabase, removalGate: InputHistoryRemovalGate = InputHistoryRemovalGate()
  ) {
    self.database = database
    self.removalGate = removalGate
  }

  /// 挿入した本文を履歴に保存する。保存しなかった理由を返し、保存したら `nil` を返す。
  ///
  /// - Parameters:
  ///   - historyEnabled: 設定で履歴が有効か。無効化との順序を保つため、書き込みの中で最新の設定を読む
  ///   - sensitivity: その時点の入力先で判定し直した結果。書き込み待ちの後、保存の直前に呼ぶ。
  ///     書き込みのキューの中で同期的に呼ぶため、メインスレッドを待たずに返す（入力先の最新の判定を保持しておき、それを返すなど）
  @discardableResult
  public func record(
    _ text: String,
    session: SessionID,
    at date: Date,
    historyEnabled: @Sendable () -> Bool,
    sensitivity: @Sendable () -> SensitiveInputDecision
  ) throws -> InputHistorySkipReason? {
    try write(
      text, rawText: nil, refinementOutcome: nil, session: session, at: date,
      generation: removalGate.current, historyEnabled: historyEnabled,
      sensitivity: { sensitivity() })
  }

  /// iOS の本体アプリの結果を履歴に保存する（iOS-HIST-02）。保存しなかった理由を返し、保存したら `nil` を返す。
  ///
  /// 本体アプリは入力先を知らないため、入力先の判定は行わない（入力先を確かめられない「閉じても録音を続ける」の結果は、
  /// 呼ぶ側が挿入か「入っていた」の後まで保存を待つ）。整形できなかった結果は、認識したままの文だけを `text` に持つ。
  /// - Parameters:
  ///   - text: 整形できたなら整形後の文、できなかったなら認識したままの文
  ///   - rawText: 整形できたときの、認識したままの文。整形できなかったときは渡しても保存しない
  ///   - generation: 結果を確保した時点の全削除の世代（`removalGate.current`）。これより後に全削除していれば保存しない
  ///   - historyEnabled: 設定で履歴が有効か。書き込みの中で最新の設定を読む
  @discardableResult
  public func record(
    _ text: String,
    rawText: String?,
    refinementOutcome: InputHistoryRefinementOutcome,
    session: SessionID,
    at date: Date,
    generation: InputHistoryRemovalGate.Generation,
    historyEnabled: @Sendable () -> Bool
  ) throws -> InputHistorySkipReason? {
    try write(
      text, rawText: refinementOutcome == .refined ? rawText : nil,
      refinementOutcome: refinementOutcome, session: session, at: date, generation: generation,
      historyEnabled: historyEnabled, sensitivity: { nil })
  }

  private func write(
    _ text: String,
    rawText: String?,
    refinementOutcome: InputHistoryRefinementOutcome?,
    session: SessionID,
    at date: Date,
    generation: InputHistoryRemovalGate.Generation,
    historyEnabled: @Sendable () -> Bool,
    /// 入力先の判定。入力先を判定しない（iOS の本体アプリ）なら `nil` を返す
    sensitivity: @Sendable () -> SensitiveInputDecision?
  ) throws -> InputHistorySkipReason? {
    guard !text.allSatisfy(\.isWhitespace) else { return .emptyText }
    let removalGate = removalGate
    return try database.writer.write { db in
      if let decision = sensitivity(), !decision.allowsHistory { return .sensitiveInput }
      guard historyEnabled() else { return .disabled }
      // 全削除の世代は書き込みの中で確かめる（全削除は世代を進めてから削除を書き込む）
      guard removalGate.current == generation else { return .removedAll }
      // 保存し直したセッションを新しい順の先頭にするため、行を作り直す
      try db.execute(
        sql: """
          INSERT OR REPLACE INTO inputHistory (sessionID, text, createdAt, rawText, refinementOutcome)
          VALUES (?, ?, ?, ?, ?)
          """,
        arguments: [
          session.rawValue.uuidString, text, date.timeIntervalSince1970, rawText,
          refinementOutcome?.rawValue,
        ])
      return nil
    }
  }

  /// 新しい順の履歴。`limit` を渡すとその件数までにする
  public func entries(limit: Int? = nil) throws -> [InputHistoryEntry] {
    try entries(matching: nil, limit: limit)
  }

  /// 新しい順の履歴のうち、整形後の文（`text`）か認識したままの文（`rawText`）に `query` を含むもの（iOS-HIST-03）。
  ///
  /// `query` は文字どおりに探す（`%` `_` `\` も普通の文字として扱う）。前後の空白を除いて空なら、すべてを返す。
  /// ASCII の英字の大文字・小文字は区別しない（全角は区別する。SQLite の LIKE と同じ）。`limit` を渡すとその件数までにする
  public func entries(matching query: String?, limit: Int? = nil) throws -> [InputHistoryEntry] {
    let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let limit = limit.map { max(0, $0) } ?? -1
    return try database.writer.read { db in
      let columns = "sessionID, text, createdAt, rawText, refinementOutcome"
      let order = "ORDER BY createdAt DESC, id DESC LIMIT ?"
      let rows: [Row]
      if trimmed.isEmpty {
        rows = try Row.fetchAll(
          db, sql: "SELECT \(columns) FROM inputHistory \(order)", arguments: [limit])
      } else {
        let pattern = "%" + Self.escapedForLike(trimmed) + "%"
        rows = try Row.fetchAll(
          db,
          sql: """
            SELECT \(columns) FROM inputHistory
            WHERE text LIKE ? ESCAPE '\\' OR rawText LIKE ? ESCAPE '\\' \(order)
            """,
          arguments: [pattern, pattern, limit])
      }
      return rows.compactMap(Self.entry(from:))
    }
  }

  /// 整形できた履歴（`refinementOutcome` が `refined`）だけを新しい順に返す。キーボードに出す最近の履歴（iOS-HIST-04）に使う
  public func refinedEntries(limit: Int) throws -> [InputHistoryEntry] {
    try database.writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT sessionID, text, createdAt, rawText, refinementOutcome FROM inputHistory
          WHERE refinementOutcome = ? ORDER BY createdAt DESC, id DESC LIMIT ?
          """,
        arguments: [InputHistoryRefinementOutcome.refined.rawValue, max(0, limit)]
      ).compactMap(Self.entry(from:))
    }
  }

  /// LIKE の特殊文字（`%` `_` と、エスケープに使う `\`）を、文字どおりに探す形にする。
  /// 結合文字が続いても（`%` と結合文字で1つの `Character` になっても）見落とさないよう、Unicode スカラーで見る
  static func escapedForLike(_ text: String) -> String {
    var escaped = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if scalar == "\\" || scalar == "%" || scalar == "_" {
        escaped.append("\\")
      }
      escaped.append(scalar)
    }
    return String(escaped)
  }

  private static func entry(from row: Row) -> InputHistoryEntry? {
    guard let uuid = UUID(uuidString: row["sessionID"]) else { return nil }
    // 知らない区分（新しい版が書いた値）は区分なしとして読む
    let outcome = (row["refinementOutcome"] as String?).flatMap(
      InputHistoryRefinementOutcome.init(rawValue:))
    return InputHistoryEntry(
      sessionID: SessionID(rawValue: uuid), text: row["text"],
      createdAt: Date(timeIntervalSince1970: row["createdAt"]), rawText: row["rawText"],
      refinementOutcome: outcome)
  }

  /// セッションの履歴を削除する。なければ何もしない
  public func remove(session: SessionID) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM inputHistory WHERE sessionID = ?",
        arguments: [session.rawValue.uuidString])
    }
  }

  /// 保存日時が `date` より前の履歴を削除する（保存期間, iOS-HIST-03）。削除した件数を返す
  @discardableResult
  public func removeEntries(createdBefore date: Date) throws -> Int {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM inputHistory WHERE createdAt < ?",
        arguments: [date.timeIntervalSince1970])
      return db.changesCount
    }
  }

  /// 保存期間を過ぎた履歴を削除する。無期限なら何もしない。削除した件数を返す
  ///
  /// `retention` は書き込みの中で最新の設定を読む。書き込みを待つ間に利用者が期間を延ばしても、前の期間で消さない
  @discardableResult
  public func removeExpired(retention: @Sendable () -> InputHistoryRetention, now: Date) throws
    -> Int
  {
    try database.writer.write { db in
      guard let cutoff = retention().cutoff(at: now) else { return 0 }
      try db.execute(
        sql: "DELETE FROM inputHistory WHERE createdAt < ?",
        arguments: [cutoff.timeIntervalSince1970])
      return db.changesCount
    }
  }

  /// 履歴をすべて削除する。履歴を無効にしたとき、利用者が消去を選んだときに使う。
  ///
  /// 削除を書き込む前に全削除の世代を進め、それより前に始めた保存が後から書き込まれないようにする
  public func removeAll() throws {
    removalGate.advance()
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM inputHistory")
    }
  }
}

/// 入力履歴の全削除の世代（iOS-HIST-03）。
///
/// 保存は結果を確保した時点の世代を覚え、書き込みの中でまだ同じ世代かを確かめる。全削除は世代を進めてから削除を書き込むため、
/// 全削除より前に確保した結果は、全削除の後に書き込まれない（設定の無効化と同じ順序の保証）。
/// プロセスの中だけで持ち、保存しない（アプリを起動し直した後に、前の起動で確保した結果を保存することはない）
public final class InputHistoryRemovalGate: Sendable {
  /// 全削除の世代
  public struct Generation: Hashable, Sendable {
    let value: UInt64
  }

  private let generation = Mutex<UInt64>(0)

  public init() {}

  /// 今の世代
  public var current: Generation { Generation(value: generation.withLock { $0 }) }

  /// 世代を進める。全削除を書き込む前に呼ぶ
  func advance() {
    generation.withLock { $0 &+= 1 }
  }
}

/// 整形の結果の区分（iOS-HIST-02）。
public enum InputHistoryRefinementOutcome: String, Hashable, Sendable, CaseIterable {
  /// 整形した（選んだ文体で整形した結果を入れた）
  case refined
  /// 整形できなかった。認識したままの文だけを残す
  case notRefined
  /// Raw モードで、文体の整形をせずに入れた。入れた文だけを残す
  case raw
}

/// 保存した入力履歴。
public struct InputHistoryEntry: Hashable, Sendable {
  public let sessionID: SessionID
  /// 整形後の文（整形できなかったときは認識したままの文。macOS は挿入した本文）
  public let text: String
  public let createdAt: Date
  /// 整形できたときの、認識したままの文（iOS）。macOS の履歴・整形できなかった履歴は `nil`
  public let rawText: String?
  /// 整形の結果の区分（iOS）。macOS の履歴は `nil`
  public let refinementOutcome: InputHistoryRefinementOutcome?

  public init(
    sessionID: SessionID, text: String, createdAt: Date, rawText: String? = nil,
    refinementOutcome: InputHistoryRefinementOutcome? = nil
  ) {
    self.sessionID = sessionID
    self.text = text
    self.createdAt = createdAt
    self.rawText = rawText
    self.refinementOutcome = refinementOutcome
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには作成時刻・区分と文字数だけを出す。
extension InputHistoryEntry: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "InputHistoryEntry(createdAt: \(createdAt.timeIntervalSince1970), length: \(text.count)"
      + ", rawLength: \(rawText.map { String($0.count) } ?? "nil")"
      + ", outcome: \(refinementOutcome?.rawValue ?? "nil"))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "createdAt": createdAt, "length": text.count, "rawLength": rawText?.count as Any,
        "refinementOutcome": refinementOutcome as Any,
      ])
  }
}

/// 履歴に保存しなかった理由。
public enum InputHistorySkipReason: Hashable, Sendable {
  /// 設定で履歴が無効（既定）
  case disabled
  /// 入力先が機密入力、または判定できない
  case sensitiveInput
  /// 本文が空
  case emptyText
  /// 結果を確保した後に、履歴を全削除した
  case removedAll
}

/// 入力履歴の保存期間（iOS-HIST-03）。既定は30日。
///
/// 保存値は rawValue で、知らない値・読めない値は既定の30日に倒す（版を上げずに足せる）
public enum InputHistoryRetention: String, Codable, Hashable, Sendable, CaseIterable {
  case sevenDays
  case thirtyDays
  case ninetyDays
  /// 期間を設けない（自動では消さない）
  case unlimited

  /// 既定の保存期間
  public static let `default`: InputHistoryRetention = .thirtyDays

  /// 保存する日数。無期限なら `nil`
  public var days: Int? {
    switch self {
    case .sevenDays: 7
    case .thirtyDays: 30
    case .ninetyDays: 90
    case .unlimited: nil
    }
  }

  /// `now` の時点で、これより前に保存した履歴を消す境目。無期限なら `nil`。
  /// 暦の日ではなく経過時間（日数 × 24時間）で数え、時刻の切り替え・タイムゾーンに左右されない
  public func cutoff(at now: Date) -> Date? {
    days.map { now.addingTimeInterval(-TimeInterval($0) * Self.secondsPerDay) }
  }

  /// `createdAt` に保存した履歴が期間を過ぎる時刻。無期限なら `nil`。`cutoff(at:)` と同じ数え方
  public func expiry(of createdAt: Date) -> Date? {
    days.map { createdAt.addingTimeInterval(TimeInterval($0) * Self.secondsPerDay) }
  }

  private static let secondsPerDay: TimeInterval = 24 * 60 * 60
}
