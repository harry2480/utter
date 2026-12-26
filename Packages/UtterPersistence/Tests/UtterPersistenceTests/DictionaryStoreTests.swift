import Foundation
import GRDB
import Testing

@testable import UtterPersistence

struct DictionaryStoreTests {
  private let store: DictionaryStore

  init() throws {
    store = DictionaryStore(database: try UtterDatabase.inMemory())
  }

  @Test("TXT-03: 辞書語を追加・一覧・削除でき、追加した順に並ぶ")
  func termsCanBeAddedListedAndRemoved() throws {
    try store.addTerm("Claude")
    try store.addTerm("utter")
    try store.addTerm("Claude")

    #expect(try store.terms() == ["Claude", "utter"])

    try store.removeTerm("Claude")
    try store.removeTerm("missing")

    #expect(try store.terms() == ["utter"])
  }

  @Test("iOS-IME-05: 辞書語に読みを付けて保存でき、読みのない語と並べて読める")
  func termsWithReadings() throws {
    try store.addTerm("Claude Code", reading: "くろーどこーど")
    try store.addTerm("utter")
    try store.addTerm("空読み", reading: "")
    #expect(
      try store.termEntries() == [
        StoredDictionaryTerm(spelling: "Claude Code", reading: "くろーどこーど"),
        StoredDictionaryTerm(spelling: "utter"),
        StoredDictionaryTerm(spelling: "空読み"),
      ])
    #expect(try store.terms() == ["Claude Code", "utter", "空読み"])
    #expect(
      try store.contentsWithReadings().terms.map(\.spelling) == ["Claude Code", "utter", "空読み"])
  }

  @Test("iOS-IME-05: 辞書語の表記と読みを直しても並びの位置は変わらない。ほかの語と同じ表記・ない語は直さない")
  func updatesTermInPlace() throws {
    try store.addTerm("Claude")
    try store.addTerm("utter")
    try store.updateTerm("Claude", spelling: "Claude Code", reading: "くろーどこーど")
    #expect(
      try store.termEntries() == [
        StoredDictionaryTerm(spelling: "Claude Code", reading: "くろーどこーど"),
        StoredDictionaryTerm(spelling: "utter"),
      ])
    try store.updateTerm("Claude Code", spelling: "Claude Code", reading: nil)
    #expect(try store.termEntries().first == StoredDictionaryTerm(spelling: "Claude Code"))
    #expect(throws: DictionaryStoreError.duplicateSpelling) {
      try store.updateTerm("utter", spelling: "Claude Code", reading: nil)
    }
    #expect(throws: DictionaryStoreError.termNotFound) {
      try store.updateTerm("missing", spelling: "new", reading: nil)
    }
    #expect(throws: DictionaryStoreError.emptySpelling) {
      try store.updateTerm("utter", spelling: "", reading: nil)
    }
    #expect(try store.terms() == ["Claude Code", "utter"])
  }

  @Test("iOS-IME-05: 辞書の編集画面で保存し直しても（読みを扱わない macOS）、残った語の読みを消さない")
  func replaceAllKeepsReadings() throws {
    try store.addTerm("Claude Code", reading: "くろーどこーど")
    try store.addTerm("utter", reading: "あったー")
    try store.replaceAll(terms: ["utter", "Claude Code", "new"], rules: [])
    #expect(
      try store.termEntries() == [
        StoredDictionaryTerm(spelling: "utter", reading: "あったー"),
        StoredDictionaryTerm(spelling: "Claude Code", reading: "くろーどこーど"),
        StoredDictionaryTerm(spelling: "new"),
      ])
  }

  @Test("TXT-03: 読みつきで置き換えると渡した読みを保存し、読みのない語は保存済みの読みを残す")
  func replaceAllWithEntriesStoresReadings() throws {
    try store.addTerm("畔崎", reading: "くろさき")
    try store.addTerm("utter", reading: "あったー")
    try store.replaceAll(
      entries: [
        StoredDictionaryTerm(spelling: "畦崎", reading: "くろさき"),
        StoredDictionaryTerm(spelling: "utter"),
      ], rules: [])
    #expect(
      try store.termEntries() == [
        StoredDictionaryTerm(spelling: "畦崎", reading: "くろさき"),
        StoredDictionaryTerm(spelling: "utter", reading: "あったー"),
      ])
  }

  @Test("TXT-03: 取り込んだ辞書語は、ない表記を末尾に足し、ある表記は位置を変えずに読みを取り込んだもので置き換える")
  func importsTermsPreferringImportedReadings() throws {
    try store.addTerm("utter")
    try store.addTerm("畔崎", reading: "あぜさき")
    try store.addTerm("大己貴", reading: "おおなむち")

    let count = try store.importTerms([
      StoredDictionaryTerm(spelling: "畔崎", reading: "くろさき"),
      StoredDictionaryTerm(spelling: "大己貴", reading: "おおなむち"),
      StoredDictionaryTerm(spelling: "豊橋", reading: "とよはし"),
    ])

    #expect(count == DictionaryImportCount(added: 1, updatedReadings: 1))
    #expect(
      try store.termEntries() == [
        StoredDictionaryTerm(spelling: "utter"),
        StoredDictionaryTerm(spelling: "畔崎", reading: "くろさき"),
        StoredDictionaryTerm(spelling: "大己貴", reading: "おおなむち"),
        StoredDictionaryTerm(spelling: "豊橋", reading: "とよはし"),
      ])
  }

  @Test("TXT-03: 空の表記を含む取り込みは何も保存しない")
  func importRejectsEmptySpellingWithoutSaving() throws {
    #expect(throws: DictionaryStoreError.emptySpelling) {
      try store.importTerms([
        StoredDictionaryTerm(spelling: "豊橋", reading: "とよはし"),
        StoredDictionaryTerm(spelling: "", reading: "から"),
      ])
    }
    #expect(try store.termEntries().isEmpty)
  }

  @Test("TXT-03: 空の辞書語・空のパターンは保存しない")
  func rejectsEmptyValues() throws {
    #expect(throws: DictionaryStoreError.emptySpelling) {
      try store.addTerm("")
    }
    #expect(throws: DictionaryStoreError.emptyPattern) {
      try store.saveRule(StoredReplacementRule(pattern: "", replacement: "x"))
    }
    #expect(try store.terms().isEmpty)
    #expect(try store.rules().isEmpty)
  }

  @Test("TXT-03: 置換ルールを追加・更新・削除でき、更新しても定義順を保つ")
  func rulesCanBeAddedUpdatedAndRemoved() throws {
    try store.saveRule(StoredReplacementRule(pattern: "くろーど", replacement: "Claude"))
    try store.saveRule(
      StoredReplacementRule(pattern: "github", replacement: "GitHub", ignoresCase: true))
    try store.saveRule(StoredReplacementRule(pattern: "くろーど", replacement: "Claude Code"))

    #expect(
      try store.rules() == [
        StoredReplacementRule(pattern: "くろーど", replacement: "Claude Code"),
        StoredReplacementRule(pattern: "github", replacement: "GitHub", ignoresCase: true),
      ])

    try store.removeRule(pattern: "くろーど")

    #expect(
      try store.rules() == [
        StoredReplacementRule(pattern: "github", replacement: "GitHub", ignoresCase: true)
      ])
  }

  @Test("TXT-03: 正規化形式が違うだけの辞書語・パターンは同じものとして扱う")
  func normalizesUnicode() throws {
    try store.addTerm("が")
    try store.addTerm("か\u{3099}")
    try store.saveRule(StoredReplacementRule(pattern: "が", replacement: "1"))
    try store.saveRule(StoredReplacementRule(pattern: "か\u{3099}", replacement: "2"))

    #expect(try store.terms().count == 1)
    #expect(try store.rules().map(\.replacement) == ["2"])

    try store.removeTerm("か\u{3099}")
    try store.removeRule(pattern: "か\u{3099}")

    #expect(try store.terms().isEmpty)
    #expect(try store.rules().isEmpty)
  }

  @Test("TXT-03: すべての辞書語と置換ルールを削除できる")
  func removeAllClearsTermsAndRules() throws {
    try store.addTerm("utter")
    try store.saveRule(StoredReplacementRule(pattern: "a", replacement: "b"))

    try store.removeAll()

    #expect(try store.terms().isEmpty)
    #expect(try store.rules().isEmpty)
  }

  @Test("TXT-03: 辞書語と置換ルールを、渡した内容と順序に置き換える")
  func replaceAllReplacesContentsInOrder() throws {
    try store.addTerm("old")
    try store.saveRule(StoredReplacementRule(pattern: "old", replacement: "x"))

    try store.replaceAll(
      terms: ["utter", "Claude", "utter"],
      rules: [
        StoredReplacementRule(pattern: "ぎっとはぶ", replacement: "GitHub"),
        StoredReplacementRule(pattern: "くろーど", replacement: "Claude", ignoresCase: true),
        StoredReplacementRule(pattern: "ぎっとはぶ", replacement: "GitHub2"),
      ])

    #expect(try store.terms() == ["utter", "Claude"])
    #expect(try store.contents().terms == store.terms())
    #expect(try store.contents().rules == store.rules())
    #expect(
      try store.rules() == [
        StoredReplacementRule(pattern: "ぎっとはぶ", replacement: "GitHub2"),
        StoredReplacementRule(pattern: "くろーど", replacement: "Claude", ignoresCase: true),
      ])
  }

  @Test("TXT-03: 空の辞書語・パターンを含む置き換えは何も保存しない")
  func replaceAllRejectsEmptyValuesWithoutChanges() throws {
    try store.addTerm("utter")
    try store.saveRule(StoredReplacementRule(pattern: "a", replacement: "b"))

    #expect(throws: DictionaryStoreError.emptySpelling) {
      try store.replaceAll(terms: ["new", ""], rules: [])
    }
    #expect(throws: DictionaryStoreError.emptyPattern) {
      try store.replaceAll(terms: [], rules: [StoredReplacementRule(pattern: "", replacement: "x")])
    }
    #expect(try store.terms() == ["utter"])
    #expect(try store.rules() == [StoredReplacementRule(pattern: "a", replacement: "b")])
  }

  @Test("TXT-03: ファイルに保存した辞書を、開き直しても読み出せる")
  func replaceAllPersistsAcrossReopen() throws {
    let directory = TemporaryDirectory()
    let url = directory.url.appendingPathComponent("utter.sqlite")
    let rules = [StoredReplacementRule(pattern: "くろーど", replacement: "Claude")]

    try DictionaryStore(database: UtterDatabase.open(at: url))
      .replaceAll(terms: ["utter"], rules: rules)
    let reopened = DictionaryStore(database: try UtterDatabase.open(at: url))

    #expect(try reopened.terms() == ["utter"])
    #expect(try reopened.rules() == rules)
  }
}

struct MonthlyUsageStoreTests {
  private let store: MonthlyUsageStore

  init() throws {
    store = MonthlyUsageStore(database: try UtterDatabase.inMemory())
  }

  private func month(_ year: Int, _ month: Int) throws -> UsageMonth {
    try UsageMonth(year: year, month: month)
  }

  @Test("AI-05: 月ごとの推定費用を加算し、Decimal の誤差なく累計する")
  func recordsMonthlyTotalsExactly() throws {
    let october = try month(2026, 10)
    try store.record(Decimal(string: "0.1")!, currencyCode: "JPY", in: october)
    try store.record(Decimal(string: "0.2")!, currencyCode: "JPY", in: october)

    #expect(try store.spent(in: october, currencyCode: "JPY") == Decimal(string: "0.3"))
    #expect(try store.spent(in: try month(2026, 11), currencyCode: "JPY") == 0)
  }

  @Test("AI-05: 月をまたいで、両端を含む期間の合計を集計する")
  func aggregatesAcrossMonths() throws {
    try store.record(10, currencyCode: "JPY", in: try month(2026, 11))
    try store.record(20, currencyCode: "JPY", in: try month(2026, 12))
    try store.record(40, currencyCode: "JPY", in: try month(2027, 1))
    try store.record(80, currencyCode: "JPY", in: try month(2027, 2))
    try store.record(5, currencyCode: "USD", in: try month(2026, 12))

    let total = try store.spent(
      from: try month(2026, 12), through: try month(2027, 1), currencyCode: "JPY")

    #expect(total == 60)
    #expect(
      try store.spent(from: try month(2027, 1), through: try month(2026, 12), currencyCode: "JPY")
        == 0)
  }

  @Test("AI-05: 通貨ごとに分けて保存し、月の古い順に一覧できる")
  func listsEntriesByMonthAndCurrency() throws {
    try store.record(3, currencyCode: "USD", in: try month(2026, 10))
    try store.record(1, currencyCode: "JPY", in: try month(2026, 10))
    try store.record(2, currencyCode: "JPY", in: try month(2026, 9))

    #expect(
      try store.entries() == [
        MonthlyUsageEntry(month: try month(2026, 9), currencyCode: "JPY", amount: 2),
        MonthlyUsageEntry(month: try month(2026, 10), currencyCode: "JPY", amount: 1),
        MonthlyUsageEntry(month: try month(2026, 10), currencyCode: "USD", amount: 3),
      ])
  }

  @Test("AI-05: 負の値・NaN・不正な通貨コードは記録せず、既存の累計を保つ")
  func rejectsInvalidRecords() throws {
    let october = try month(2026, 10)
    try store.record(5, currencyCode: "JPY", in: october)

    #expect(throws: MonthlyUsageStoreError.negativeAmount) {
      try store.record(-1, currencyCode: "JPY", in: october)
    }
    #expect(throws: MonthlyUsageStoreError.invalidAmount) {
      try store.record(Decimal.nan, currencyCode: "JPY", in: october)
    }
    for code in ["jpy", "JP", "JPYY", "円円円"] {
      #expect(throws: MonthlyUsageStoreError.invalidCurrencyCode) {
        try store.record(1, currencyCode: code, in: october)
      }
    }
    #expect(try store.spent(in: october, currencyCode: "JPY") == 5)
  }

  @Test("AI-05: 加算後の累計が Decimal で表せなければ拒否し、既存の累計を保つ")
  func rejectsOverflowingTotal() throws {
    let october = try month(2026, 10)
    try store.record(Decimal.greatestFiniteMagnitude, currencyCode: "JPY", in: october)

    #expect(throws: MonthlyUsageStoreError.totalOverflow) {
      try store.record(Decimal.greatestFiniteMagnitude, currencyCode: "JPY", in: october)
    }
    #expect(try store.spent(in: october, currencyCode: "JPY") == Decimal.greatestFiniteMagnitude)
  }

  @Test("AI-05: 月をまたいだ合計が Decimal で表せなければ、期間の集計を拒否する")
  func rejectsOverflowingRangeTotal() throws {
    let november = try month(2026, 11)
    let december = try month(2026, 12)
    try store.record(Decimal.greatestFiniteMagnitude, currencyCode: "JPY", in: november)
    try store.record(Decimal.greatestFiniteMagnitude, currencyCode: "JPY", in: december)

    #expect(throws: MonthlyUsageStoreError.totalOverflow) {
      try store.spent(from: november, through: december, currencyCode: "JPY")
    }
    #expect(
      try store.spent(from: november, through: november, currencyCode: "JPY")
        == Decimal.greatestFiniteMagnitude)
  }

  @Test("AI-05: 範囲外の年月は作れない", arguments: [(2026, 0), (2026, 13), (0, 1), (10_000, 1)])
  func rejectsInvalidMonth(_ year: Int, _ month: Int) {
    #expect(throws: MonthlyUsageStoreError.invalidMonth) {
      try UsageMonth(year: year, month: month)
    }
  }

  @Test("AI-05: 月の記録・すべての記録を削除できる")
  func removesRecords() throws {
    try store.record(1, currencyCode: "JPY", in: try month(2026, 9))
    try store.record(2, currencyCode: "JPY", in: try month(2026, 10))
    try store.record(3, currencyCode: "USD", in: try month(2026, 10))

    try store.remove(month: try month(2026, 10))
    #expect(
      try store.entries() == [
        MonthlyUsageEntry(month: try month(2026, 9), currencyCode: "JPY", amount: 1)
      ])

    try store.removeAll()
    #expect(try store.entries().isEmpty)
  }
}

struct UtterDatabaseTests {
  private let directory = TemporaryDirectory()

  @Test("TXT-03, AI-05: ファイルに保存した辞書と使用量は、開き直しても復元できる")
  func persistsAcrossReopen() throws {
    let url = directory.url.appendingPathComponent("utter.sqlite")
    let october = try UsageMonth(year: 2026, month: 10)
    do {
      let database = try UtterDatabase.open(at: url)
      try DictionaryStore(database: database).addTerm("utter")
      try MonthlyUsageStore(database: database).record(
        Decimal(string: "1.25")!, currencyCode: "JPY", in: october)
    }

    let reopened = try UtterDatabase.open(at: url)

    #expect(try DictionaryStore(database: reopened).terms() == ["utter"])
    #expect(
      try MonthlyUsageStore(database: reopened).spent(in: october, currencyCode: "JPY")
        == Decimal(string: "1.25"))
  }

  @Test("iOS-IME-05: 読みの列を足す前（v4）に保存した辞書語を、移行の後も読みなしで読める")
  func migratesTermsWithoutReadings() throws {
    let url = directory.url.appendingPathComponent("utter.sqlite")
    try FileManager.default.createDirectory(at: directory.url, withIntermediateDirectories: true)
    do {
      let queue = try DatabaseQueue(path: url.path)
      try UtterDatabase.migrator.migrate(queue, upTo: "v4")
      try queue.write { db in
        try db.execute(sql: "INSERT INTO dictionaryTerm (spelling) VALUES ('utter')")
      }
    }
    let migrated = DictionaryStore(database: try UtterDatabase.open(at: url))
    #expect(try migrated.termEntries() == [StoredDictionaryTerm(spelling: "utter")])
    #expect(try migrated.terms() == ["utter"])
  }

  @Test("TXT-03, AI-05: スキーマ移行は版ごとに一度だけ適用され、開き直しても再適用しない")
  func appliesMigrationsOnce() throws {
    let url = directory.url.appendingPathComponent("utter.sqlite")
    let first = try UtterDatabase.open(at: url)
    let second = try UtterDatabase.open(at: url)

    let applied = try second.writer.read { db in
      try UtterDatabase.migrator.appliedMigrations(db)
    }
    #expect(
      applied == [
        "v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11", "v12", "v13", "v14",
        "v15", "v16",
      ])
    #expect(try first.writer.read { db in try UtterDatabase.migrator.hasCompletedMigrations(db) })
  }
}
