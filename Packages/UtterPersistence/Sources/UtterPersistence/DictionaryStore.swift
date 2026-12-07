import Foundation
import GRDB

/// ユーザー辞書の保存層（TXT-03）。
///
/// 辞書語と用語置換ルールを保存する。読み出した値から UtterText の `UserDictionary` を組み立てるのは呼び出し側の責務で、
/// ルール同士の競合の検証もそこで行う。UtterText に依存しないよう、ここでは文字列として扱う。
///
/// SQLite はバイト単位で比べるため、辞書語とパターンは Unicode の正規化形式（NFC）をそろえて保存・照合する。
public struct DictionaryStore: Sendable {
  private let database: UtterDatabase

  public init(database: UtterDatabase) {
    self.database = database
  }

  /// 追加した順の辞書語
  public func terms() throws -> [String] {
    try database.writer.read(Self.fetchTerms)
  }

  /// 追加した順の辞書語と読み（iOS-IME-05）
  public func termEntries() throws -> [StoredDictionaryTerm] {
    try database.writer.read(Self.fetchTermEntries)
  }

  /// 辞書語を追加する。すでにあれば何もしない（読みを付けて足そうとしたときは、読みを黙って捨てないよう `.duplicateSpelling`）
  /// - Parameter reading: 読み。`nil` か空なら読みなし。検証は呼び出し側（UtterText の `DictionaryTerm`）で行う
  public func addTerm(_ spelling: String, reading: String? = nil) throws {
    guard !spelling.isEmpty else { throw DictionaryStoreError.emptySpelling }
    try database.writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO dictionaryTerm (spelling, reading) VALUES (?, ?)
          ON CONFLICT(spelling) DO NOTHING
          """,
        arguments: [spelling.normalized, reading.storedReading])
      if db.changesCount == 0, reading.storedReading != nil {
        throw DictionaryStoreError.duplicateSpelling
      }
    }
  }

  /// 辞書語 `original` の表記と読みを書き換える。追加した順の位置は変えない（iOS の辞書の編集, iOS-IME-05）
  /// - Throws: `original` がなければ `.termNotFound`、ほかの辞書語と同じ表記になるなら `.duplicateSpelling`
  public func updateTerm(_ original: String, spelling: String, reading: String?) throws {
    guard !spelling.isEmpty else { throw DictionaryStoreError.emptySpelling }
    try database.writer.write { db in
      let others =
        try Int.fetchOne(
          db, sql: "SELECT COUNT(*) FROM dictionaryTerm WHERE spelling = ? AND spelling <> ?",
          arguments: [spelling.normalized, original.normalized]) ?? 0
      guard others == 0 else { throw DictionaryStoreError.duplicateSpelling }
      try db.execute(
        sql: "UPDATE dictionaryTerm SET spelling = ?, reading = ? WHERE spelling = ?",
        arguments: [spelling.normalized, reading.storedReading, original.normalized])
      guard db.changesCount > 0 else { throw DictionaryStoreError.termNotFound }
    }
  }

  /// 辞書語を削除する。なければ何もしない
  public func removeTerm(_ spelling: String) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM dictionaryTerm WHERE spelling = ?", arguments: [spelling.normalized])
    }
  }

  /// 定義順の置換ルール
  public func rules() throws -> [StoredReplacementRule] {
    try database.writer.read(Self.fetchRules)
  }

  /// 辞書語と置換ルールを、同じ時点の内容として読み出す（1つの読み取りで行う）
  public func contents() throws -> (terms: [String], rules: [StoredReplacementRule]) {
    try database.writer.read { db in
      (try Self.fetchTerms(db), try Self.fetchRules(db))
    }
  }

  /// 辞書語（読みを含む）と置換ルールを、同じ時点の内容として読み出す（1つの読み取りで行う）
  public func contentsWithReadings() throws -> (
    terms: [StoredDictionaryTerm], rules: [StoredReplacementRule]
  ) {
    try database.writer.read { db in
      (try Self.fetchTermEntries(db), try Self.fetchRules(db))
    }
  }

  private static func fetchTerms(_ db: Database) throws -> [String] {
    try String.fetchAll(db, sql: "SELECT spelling FROM dictionaryTerm ORDER BY id")
  }

  private static func fetchTermEntries(_ db: Database) throws -> [StoredDictionaryTerm] {
    try Row.fetchAll(db, sql: "SELECT spelling, reading FROM dictionaryTerm ORDER BY id").map {
      StoredDictionaryTerm(spelling: $0["spelling"], reading: $0["reading"])
    }
  }

  private static func fetchRules(_ db: Database) throws -> [StoredReplacementRule] {
    try Row.fetchAll(
      db, sql: "SELECT pattern, replacement, ignoresCase FROM replacementRule ORDER BY id"
    ).map { row in
      StoredReplacementRule(
        pattern: row["pattern"], replacement: row["replacement"], ignoresCase: row["ignoresCase"])
    }
  }

  /// 置換ルールを追加する。同じパターンのルールがあれば、定義順を保ったまま置換後の表記と大文字小文字の扱いを更新する
  public func saveRule(_ rule: StoredReplacementRule) throws {
    guard !rule.pattern.isEmpty else { throw DictionaryStoreError.emptyPattern }
    try database.writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO replacementRule (pattern, replacement, ignoresCase) VALUES (?, ?, ?)
          ON CONFLICT(pattern) DO UPDATE SET
            replacement = excluded.replacement, ignoresCase = excluded.ignoresCase
          """,
        arguments: [rule.pattern.normalized, rule.replacement, rule.ignoresCase])
    }
  }

  /// パターンが一致する置換ルールを削除する。なければ何もしない
  public func removeRule(pattern: String) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM replacementRule WHERE pattern = ?", arguments: [pattern.normalized])
    }
  }

  /// 辞書語と置換ルールを、渡した内容と順序に置き換える（辞書の編集画面の保存, TXT-03）。
  ///
  /// 1つのトランザクションで行い、失敗したら保存済みの内容を変えない。空の辞書語・パターンがあれば何も保存せずに失敗する。
  /// 重複する辞書語は最初のものだけを、同じパターンのルールは最初の位置に最後の内容を残す（`addTerm` / `saveRule` と同じ扱い）。
  /// 辞書語の読みは、同じ表記の語が保存済みならその読みを残す（読みを扱わない macOS の画面で保存しても、読みを消さない）
  public func replaceAll(terms: [String], rules: [StoredReplacementRule]) throws {
    try replaceAll(entries: terms.map { StoredDictionaryTerm(spelling: $0) }, rules: rules)
  }

  /// 辞書語（読みを含む）と置換ルールを、渡した内容と順序に置き換える（`replaceAll(terms:rules:)` と同じ扱い）。
  /// 読みが `nil` の語は、同じ表記の語が保存済みならその読みを残す
  public func replaceAll(entries: [StoredDictionaryTerm], rules: [StoredReplacementRule]) throws {
    if entries.contains(where: \.spelling.isEmpty) { throw DictionaryStoreError.emptySpelling }
    if rules.contains(where: \.pattern.isEmpty) { throw DictionaryStoreError.emptyPattern }
    try database.writer.write { db in
      let readings = Dictionary(
        try Self.fetchTermEntries(db).compactMap { entry in
          entry.reading.map { (entry.spelling, $0) }
        }, uniquingKeysWith: { first, _ in first })
      try db.execute(sql: "DELETE FROM dictionaryTerm")
      try db.execute(sql: "DELETE FROM replacementRule")
      for entry in entries {
        let spelling = entry.spelling.normalized
        try db.execute(
          sql: """
            INSERT INTO dictionaryTerm (spelling, reading) VALUES (?, ?)
            ON CONFLICT(spelling) DO NOTHING
            """,
          arguments: [spelling, entry.reading.storedReading ?? readings[spelling]])
      }
      for rule in rules {
        try db.execute(
          sql: """
            INSERT INTO replacementRule (pattern, replacement, ignoresCase) VALUES (?, ?, ?)
            ON CONFLICT(pattern) DO UPDATE SET
              replacement = excluded.replacement, ignoresCase = excluded.ignoresCase
            """,
          arguments: [rule.pattern.normalized, rule.replacement, rule.ignoresCase])
      }
    }
  }

  /// ほかの辞書から取り込んだ読みつきの辞書語を足す（macOS のテキスト置換の取り込み, TXT-03）。
  ///
  /// 1つのトランザクションで行い、失敗したら保存済みの内容を変えない。ない表記は末尾に足し、同じ表記が保存済みなら
  /// 位置を変えずに読みを取り込んだもので置き換える（取り込み元の読みを優先する）。空の表記があれば何も保存せずに失敗する
  /// - Returns: 足した数と、読みを置き換えた数（読みが同じだった語は数えない）
  @discardableResult
  public func importTerms(_ terms: [StoredDictionaryTerm]) throws -> DictionaryImportCount {
    if terms.contains(where: \.spelling.isEmpty) { throw DictionaryStoreError.emptySpelling }
    return try database.writer.write { db in
      var count = DictionaryImportCount()
      for term in terms {
        let spelling = term.spelling.normalized
        let reading = term.reading.storedReading
        let stored = try Row.fetchOne(
          db, sql: "SELECT reading FROM dictionaryTerm WHERE spelling = ?", arguments: [spelling])
        guard let stored else {
          try db.execute(
            sql: "INSERT INTO dictionaryTerm (spelling, reading) VALUES (?, ?)",
            arguments: [spelling, reading])
          count.added += 1
          continue
        }
        let current: String? = stored["reading"]
        guard let reading, current != reading else { continue }
        try db.execute(
          sql: "UPDATE dictionaryTerm SET reading = ? WHERE spelling = ?",
          arguments: [reading, spelling])
        count.updatedReadings += 1
      }
      return count
    }
  }

  /// 辞書語と置換ルールをすべて削除する
  public func removeAll() throws {
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM dictionaryTerm")
      try db.execute(sql: "DELETE FROM replacementRule")
    }
  }
}

/// 取り込んだ辞書語の数（`DictionaryStore.importTerms`）
public struct DictionaryImportCount: Hashable, Sendable {
  /// 新しく足した辞書語の数
  public var added = 0
  /// 保存済みの辞書語の読みを置き換えた数
  public var updatedReadings = 0

  public init(added: Int = 0, updatedReadings: Int = 0) {
    self.added = added
    self.updatedReadings = updatedReadings
  }
}

/// 保存された辞書語と読み（TXT-03, iOS-IME-05）
public struct StoredDictionaryTerm: Hashable, Sendable, Identifiable {
  public let spelling: String
  /// 表記（辞書語の中で重ならない）
  public var id: String { spelling }
  /// 読み（ひらがな）。ないときは `nil`
  public let reading: String?

  public init(spelling: String, reading: String? = nil) {
    self.spelling = spelling
    self.reading = reading
  }
}

/// 保存された用語置換ルール（TXT-03）。UtterText の `ReplacementRule` と同じ項目を持つ
public struct StoredReplacementRule: Hashable, Sendable {
  public let pattern: String
  public let replacement: String
  public let ignoresCase: Bool

  public init(pattern: String, replacement: String, ignoresCase: Bool = false) {
    self.pattern = pattern
    self.replacement = replacement
    self.ignoresCase = ignoresCase
  }
}

extension String {
  /// 保存・照合に使う正規化形式（NFC）
  fileprivate var normalized: String { precomposedStringWithCanonicalMapping }
}

extension String? {
  /// 保存する読み。空なら読みなし（NULL）
  fileprivate var storedReading: String? {
    guard let self, !self.isEmpty else { return nil }
    return self.precomposedStringWithCanonicalMapping
  }
}

/// 辞書の保存エラー。利用者の入力は含めない
public enum DictionaryStoreError: Error, Hashable, Sendable {
  case emptySpelling
  case emptyPattern
  /// ほかの辞書語と同じ表記になる
  case duplicateSpelling
  /// 書き換える辞書語がない
  case termNotFound
}
