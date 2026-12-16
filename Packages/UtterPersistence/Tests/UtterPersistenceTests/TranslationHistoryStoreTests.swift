import Foundation
import GRDB
import Testing
import UtterCore

@testable import UtterPersistence

/// 翻訳の履歴（TRN-12）。一時ディレクトリのデータベースで確かめる（終わると消す）
struct TranslationHistoryStoreTests {
  private let temporary = TemporaryDirectory()
  private let databaseURL: URL
  private let store: TranslationHistoryStore
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
  private static let day: TimeInterval = 24 * 60 * 60

  private static let editor = "com.example.editor"
  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: editor))

  init() throws {
    databaseURL = temporary.url.appendingPathComponent("translation.sqlite")
    store = TranslationHistoryStore(database: try UtterDatabase.open(at: databaseURL))
  }

  private func entry(
    id: UUID = UUID(), source: String = "Thanks.",
    candidates: [TranslationHistoryEntry.Candidate] = [
      .init(tone: "natural", text: "ありがとう。"), .init(tone: "polite", text: "ありがとうございます。"),
    ]
  ) -> TranslationHistoryEntry {
    TranslationHistoryEntry(
      id: id, createdAt: createdAt, source: source, sourceLanguage: "en", target: "ja",
      candidates: candidates, note: "解説")
  }

  @discardableResult
  private func record(
    _ entry: TranslationHistoryEntry, after seconds: TimeInterval = 0, enabled: Bool = true,
    retention: AskHistoryRetention = .sevenDays, decision: SensitiveInputDecision = allowed,
    generation: InputHistoryRemovalGate.Generation? = nil
  ) throws -> TranslationHistorySkipReason? {
    try store.record(
      entry, startDecision: decision, generation: generation ?? store.removalGate.current,
      now: createdAt.addingTimeInterval(seconds), historyEnabled: { enabled },
      retention: { retention })
  }

  @Test("TRN-12: 訳した原文・訳案・解説・言語をこの Mac に保存し、新しい順に読める")
  func recordsAndReadsNewestFirst() throws {
    let first = entry(source: "Hello.")
    let second = entry(source: "Thanks.")
    #expect(try record(first) == nil)
    #expect(try record(second, after: 60) == nil)

    let entries = try store.entries()
    #expect(entries.map(\.source) == ["Thanks.", "Hello."])
    #expect(entries[0].id == second.id)
    #expect(entries[0].candidates == second.candidates)
    #expect(entries[0].note == "解説")
    #expect(entries[0].sourceLanguage == "en")
    #expect(entries[0].target == "ja")
    #expect(entries[0].updatedAt == createdAt.addingTimeInterval(60))
  }

  @Test("TRN-12: 同じ翻訳（言い直し・訳す先の切り替え）は置き換え、件数を増やさない")
  func sameEntryIsReplaced() throws {
    let id = UUID()
    try record(entry(id: id))
    try record(
      entry(id: id, candidates: [.init(tone: "casual", text: "ありがと")]), after: 30)

    let entries = try store.entries()
    #expect(entries.count == 1)
    #expect(entries[0].candidates.map(\.tone) == ["casual"])
    #expect(entries[0].createdAt == createdAt)
  }

  @Test("TRN-12: 履歴をオフにしていれば残さない")
  func doesNotRecordWhenDisabled() throws {
    #expect(try record(entry(), enabled: false) == .disabled)
    #expect(try store.entries().isEmpty)
  }

  @Test(
    "TRN-12, 7章: 機密・除外アプリ・パスワード欄・判定できない入力先で始めた翻訳は、設定を読まずに残さない",
    arguments: [
      SensitiveInputContext(secureField: .on, secureEventInput: .off, app: editor),
      SensitiveInputContext(secureField: .off, secureEventInput: .on, app: editor),
      SensitiveInputContext(secureField: .unknown, secureEventInput: .off, app: editor),
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: nil),
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.vault"),
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.excluded"),
    ])
  func doesNotRecordSensitiveStart(_ context: SensitiveInputContext) throws {
    let decision = SensitiveInputPolicy(
      sensitiveApps: ["com.example.vault"], excludedApps: ["com.example.excluded"]
    ).decide(context)
    let reason = try store.record(
      entry(), startDecision: decision, generation: store.removalGate.current, now: createdAt,
      historyEnabled: {
        Issue.record("機密入力では設定を読まない")
        return true
      }, retention: { .sevenDays })

    #expect(reason == .sensitiveInput)
    #expect(try store.entries().isEmpty)
  }

  @Test("TRN-12: 原文が空・訳案がない翻訳は残さない")
  func doesNotRecordEmpty() throws {
    #expect(try record(entry(source: "  ")) == .empty)
    #expect(try record(entry(candidates: [.init(tone: "natural", text: " ")])) == .empty)
    #expect(try store.entries().isEmpty)
  }

  @Test("TRN-12: 保存の前に、保持期間（既定7日）を過ぎた履歴を消す")
  func removesExpiredBeforeRecording() throws {
    try record(entry(source: "old"))
    try record(entry(source: "new"), after: 8 * Self.day)

    #expect(try store.entries().map(\.source) == ["new"])
  }

  @Test("TRN-12: 起動時の整理で、保持期間を過ぎた履歴だけを消す")
  func removeExpiredKeepsRecent() throws {
    try record(entry(source: "old"))
    try record(entry(source: "recent"), after: 6 * Self.day)

    let removed = try store.removeExpired(
      retention: .sevenDays, now: createdAt.addingTimeInterval(7 * Self.day + 1))
    #expect(removed == 1)
    #expect(try store.entries().map(\.source) == ["recent"])
    #expect(AskHistoryRetention.default == .sevenDays)
  }

  @Test("TRN-12: 全部消すと、消す前に始めた翻訳の保存も書き込まない")
  func removeAllDropsEarlierSaves() throws {
    let generation = store.removalGate.current
    try record(entry())
    try store.removeAll()

    #expect(try store.entries().isEmpty)
    #expect(try record(entry(), generation: generation) == .removedAll)
    #expect(try store.entries().isEmpty)
    #expect(try record(entry()) == nil)
  }

  @Test("TRN-12: 1件だけ消せる")
  func removesOne() throws {
    let kept = entry(source: "kept")
    let removed = entry(source: "removed")
    try record(kept)
    try record(removed, after: 1)
    try store.remove(entry: removed.id)

    #expect(try store.entries().map(\.id) == [kept.id])
  }

  @Test("TRN-11: 文字列表現・リフレクションに原文・訳案を出さない")
  func descriptionHidesText() {
    let value = entry(source: "Secret source", candidates: [.init(tone: "natural", text: "秘密の訳")])
    let texts = [
      String(describing: value), String(reflecting: value), String(describing: value.candidates),
      String(describing: Mirror(reflecting: value).children.map(\.value)),
    ]
    for text in texts {
      #expect(!text.contains("Secret"))
      #expect(!text.contains("秘密"))
    }
  }

  @Test("TRN-12: 履歴の設定は既定で残さない（オプトイン）・7日。保存していない値は既定に戻す")
  func preferencesDefaults() throws {
    let defaults = TranslationPreferences()
    #expect(!defaults.historyEnabled)
    #expect(defaults.historyRetention == .sevenDays)

    let old = try JSONDecoder().decode(
      TranslationPreferences.self, from: Data(#"{"defaultTarget":"ja"}"#.utf8))
    #expect(!old.historyEnabled)
    #expect(old.historyRetention == .sevenDays)

    var changed = TranslationPreferences()
    changed.historyEnabled = true
    changed.historyRetention = .thirtyDays
    let decoded = try JSONDecoder().decode(
      TranslationPreferences.self, from: try JSONEncoder().encode(changed))
    #expect(decoded.historyEnabled)
    #expect(decoded.historyRetention == .thirtyDays)
  }

  // MARK: キーフレーズ（TRN-15）

  private static let keyPhrase = TranslationHistoryEntry.KeyPhrase(
    phrase: "take a look at", isFrequent: true, pronunciation: "/teɪk ə lʊk æt/",
    meanings: [.init(partOfSpeech: "idiom", text: "〜を見る")],
    example: .init(sentence: "Let me take a look at it.", translation: "見てみます。"),
    synonyms: ["check", "review"])

  @Test("TRN-15: キーフレーズも保存し、開き直すと同じ形で読める。キーフレーズのない翻訳は空で読める")
  func recordsKeyPhrases() throws {
    let base = entry(source: "Let me take a look at it.")
    let withPhrases = TranslationHistoryEntry(
      id: base.id, createdAt: base.createdAt, source: base.source,
      sourceLanguage: base.sourceLanguage, target: base.target, candidates: base.candidates,
      note: base.note, keyPhrases: [Self.keyPhrase])
    let without = entry(source: "Thanks.")
    try record(withPhrases)
    try record(without, after: 60)

    let entries = try store.entries()
    #expect(entries.first { $0.id == withPhrases.id }?.keyPhrases == [Self.keyPhrase])
    #expect(entries.first { $0.id == without.id }?.keyPhrases == [])
    let stored = try UtterDatabase.open(at: databaseURL).writer.read { db in
      try String?.fetchOne(
        db, sql: "SELECT keyPhrases FROM translationHistory WHERE entryID = ?",
        arguments: [without.id.uuidString]) ?? nil
    }
    #expect(stored == nil)
  }

  @Test("TRN-15: v7 で保存した翻訳の履歴は、v8 に移したあともキーフレーズなしで読める。読めないキーフレーズは空にして訳案は読む")
  func migratesFromV7() throws {
    let url = temporary.url.appendingPathComponent("v7.sqlite")
    let queue = try DatabaseQueue(path: url.path)
    try UtterDatabase.migrator.migrate(queue, upTo: "v7")
    let id = UUID()
    try queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO translationHistory
            (entryID, createdAt, updatedAt, source, sourceLanguage, target, candidates, note)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          id.uuidString, createdAt.timeIntervalSince1970, createdAt.timeIntervalSince1970,
          "Hello.", "en", "ja", #"[{"tone":"natural","text":"こんにちは。"}]"#, nil,
        ])
    }
    try queue.close()

    let migrated = TranslationHistoryStore(database: try UtterDatabase.open(at: url))
    let entries = try migrated.entries()
    #expect(entries.map(\.id) == [id])
    #expect(entries.first?.keyPhrases == [])
    #expect(entries.first?.candidates == [.init(tone: "natural", text: "こんにちは。")])

    // 壊れたキーフレーズの JSON でも、訳案は読める
    try UtterDatabase.open(at: url).writer.write { db in
      try db.execute(sql: "UPDATE translationHistory SET keyPhrases = '{broken'")
    }
    #expect(try migrated.entries().first?.candidates.count == 1)
    #expect(try migrated.entries().first?.keyPhrases == [])
  }

  @Test("TRN-17: 続きの質問と回答も保存し、開き直すと聞いた順に読める。回答が空のやり取りは残さない")
  func recordsFollowUps() throws {
    let base = entry(source: "Let me take a look at it.")
    let withFollowUps = TranslationHistoryEntry(
      id: base.id, createdAt: base.createdAt, source: base.source,
      sourceLanguage: base.sourceLanguage, target: base.target, candidates: base.candidates,
      note: base.note,
      followUps: [
        .init(question: "もう少し詳しく解説して", answer: "「見てみる」の意味です。"),
        .init(question: "止めた質問", answer: " "),
        .init(question: "例文は？", answer: "Take a look at this."),
      ])
    let without = entry(source: "Thanks.")
    try record(withFollowUps)
    try record(without, after: 60)

    let entries = try store.entries()
    #expect(
      entries.first { $0.id == withFollowUps.id }?.followUps == [
        .init(question: "もう少し詳しく解説して", answer: "「見てみる」の意味です。"),
        .init(question: "例文は？", answer: "Take a look at this."),
      ])
    #expect(entries.first { $0.id == without.id }?.followUps == [])
    let stored = try UtterDatabase.open(at: databaseURL).writer.read { db in
      try String?.fetchOne(
        db, sql: "SELECT followUps FROM translationHistory WHERE entryID = ?",
        arguments: [without.id.uuidString]) ?? nil
    }
    #expect(stored == nil)
    // 本文は文字列表現に出さない（TRN-11）
    let description = String(describing: entries[1])
    #expect(!description.contains("見てみる"))
    #expect(!String(describing: withFollowUps.followUps[0]).contains("詳しく"))
  }

  @Test("TRN-17: v8 で保存した翻訳の履歴は、v9 に移したあとも続きの質問なしで読める。読めない続きの質問は空にして訳案は読む")
  func migratesFromV8() throws {
    let url = temporary.url.appendingPathComponent("v8.sqlite")
    let queue = try DatabaseQueue(path: url.path)
    try UtterDatabase.migrator.migrate(queue, upTo: "v8")
    let id = UUID()
    try queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO translationHistory
            (entryID, createdAt, updatedAt, source, sourceLanguage, target, candidates, note,
             keyPhrases)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          id.uuidString, createdAt.timeIntervalSince1970, createdAt.timeIntervalSince1970,
          "Hello.", "en", "ja", #"[{"tone":"natural","text":"こんにちは。"}]"#, nil, nil,
        ])
    }
    try queue.close()

    let migrated = TranslationHistoryStore(database: try UtterDatabase.open(at: url))
    let entries = try migrated.entries()
    #expect(entries.map(\.id) == [id])
    #expect(entries.first?.followUps == [])
    #expect(entries.first?.candidates == [.init(tone: "natural", text: "こんにちは。")])

    try UtterDatabase.open(at: url).writer.write { db in
      try db.execute(sql: "UPDATE translationHistory SET followUps = '{broken'")
    }
    #expect(try migrated.entries().first?.candidates.count == 1)
    #expect(try migrated.entries().first?.followUps == [])
  }

  @Test("TRN-11: キーフレーズとその意味・例文の文字列表現に本文を出さない")
  func keyPhraseDescriptionHidesText() throws {
    let meaning = try #require(Self.keyPhrase.meanings.first)
    let example = try #require(Self.keyPhrase.example)
    let values: [Any] = [Self.keyPhrase, meaning, example]
    let texts = values.flatMap { value in
      [
        String(describing: value), String(reflecting: value),
        String(describing: Mirror(reflecting: value).children.map(\.value)),
      ]
    }
    for text in texts {
      #expect(!text.contains("take a look"))
      #expect(!text.contains("見る"))
      #expect(!text.contains("見てみます"))
    }
  }

  @Test("TRN-15: キーフレーズを出す設定は既定でオン、カードは既定で閉じる。保存していない値は既定に戻し、保存した値は読み戻せる")
  func keyPhrasePreferences() throws {
    let defaults = TranslationPreferences()
    #expect(defaults.showsKeyPhrases)
    #expect(!defaults.keyPhrasesExpanded)

    let old = try JSONDecoder().decode(
      TranslationPreferences.self, from: Data(#"{"defaultTarget":"ja","showsKeyPhrases":"x"}"#.utf8)
    )
    #expect(old.showsKeyPhrases)
    #expect(!old.keyPhrasesExpanded)

    var changed = TranslationPreferences()
    changed.showsKeyPhrases = false
    changed.keyPhrasesExpanded = true
    let decoded = try JSONDecoder().decode(
      TranslationPreferences.self, from: try JSONEncoder().encode(changed))
    #expect(!decoded.showsKeyPhrases)
    #expect(decoded.keyPhrasesExpanded)
  }
}
