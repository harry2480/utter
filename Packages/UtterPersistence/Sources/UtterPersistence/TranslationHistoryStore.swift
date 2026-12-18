import Foundation
import GRDB
import UtterCore

/// 翻訳の履歴の保存層（TRN-12, 7章）。
///
/// 訳した原文と訳案を、この Mac の中だけに保存する。同期しない。設定（`TranslationPreferences.historyEnabled`）が
/// 有効なときだけ保存する（既定は有効）。1回の翻訳につき1件で、言い直し・訳す先の切り替えで訳案が変わるたびに同じ件を保存し直す。
/// 作りは質問の履歴（`AskHistoryStore`, ASK-08）にそろえる。
/// - 機密・除外アプリ・パスワード欄で始めた翻訳（判定できなかったときを含む）は残さない
/// - 保存の前に、保持期間（`AskHistoryRetention`。質問の履歴と同じ選択肢）を過ぎた履歴を消す。起動時は `removeExpired` を呼ぶ
/// - 履歴を無効にするときは、設定を先に無効にしてから `removeAll()` を呼ぶ。`record` は設定を書き込みの中で読むため、
///   無効にする前に始まった保存も無効にした後に書き込まれない。全削除の前に始めた保存（`removalGate` の世代が古い）も書き込まない
/// - 本文はログ・統計に出さない。削除した本文がファイルに残らないよう、`UtterDatabase` は削除した領域を上書きする設定で開く
public struct TranslationHistoryStore: Sendable {
  private let database: UtterDatabase
  /// 全削除の世代。保存と設定の全削除で同じものを共有する
  public let removalGate: InputHistoryRemovalGate

  public init(
    database: UtterDatabase, removalGate: InputHistoryRemovalGate = InputHistoryRemovalGate()
  ) {
    self.database = database
    self.removalGate = removalGate
  }

  /// 翻訳を履歴に保存する（同じ `id` は置き換える）。保存しなかった理由を返し、保存したら `nil` を返す。
  ///
  /// - Parameters:
  ///   - entry: 保存する翻訳。原文が空・訳案がなければ保存しない
  ///   - startDecision: 翻訳を始めたときの入力先の判定。機密入力なら保存しない
  ///   - generation: 翻訳を始めた時点の全削除の世代（`removalGate.current`）。これより後に全削除していれば保存しない
  ///   - now: 保存する時刻。最終更新にし、保持期間の判定にも使う
  ///   - historyEnabled: 設定で履歴が有効か。無効化との順序を保つため、書き込みの中で最新の設定を読む
  ///   - retention: 保持期間。書き込みの中で最新の設定を読み、過ぎた履歴を保存の前に消す
  @discardableResult
  public func record(
    _ entry: TranslationHistoryEntry,
    startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation,
    now: Date,
    historyEnabled: @Sendable () -> Bool,
    retention: @Sendable () -> AskHistoryRetention
  ) throws -> TranslationHistorySkipReason? {
    guard startDecision.allowsHistory else { return .sensitiveInput }
    let candidates = entry.candidates.filter { !$0.text.allSatisfy(\.isWhitespace) }
    guard !entry.source.allSatisfy(\.isWhitespace), !candidates.isEmpty else { return .empty }
    let encoded = String(decoding: try Self.encoder.encode(candidates), as: UTF8.self)
    let keyPhrases: String? =
      entry.keyPhrases.isEmpty
      ? nil : String(decoding: try Self.encoder.encode(entry.keyPhrases), as: UTF8.self)
    // 回答が空のやり取り（届く前に止めたなど）は残さない
    let followUps = entry.followUps.filter { !$0.answer.allSatisfy(\.isWhitespace) }
    let encodedFollowUps: String? =
      followUps.isEmpty
      ? nil : String(decoding: try Self.encoder.encode(followUps), as: UTF8.self)
    let removalGate = removalGate
    return try database.writer.write { db in
      guard historyEnabled() else { return .disabled }
      guard removalGate.current == generation else { return .removedAll }
      try Self.deleteExpired(db, retention: retention(), now: now)
      try db.execute(
        sql: """
          INSERT OR REPLACE INTO translationHistory
            (entryID, createdAt, updatedAt, source, sourceLanguage, target, candidates, note,
             keyPhrases, followUps)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          entry.id.uuidString, entry.createdAt.timeIntervalSince1970, now.timeIntervalSince1970,
          entry.source, entry.sourceLanguage, entry.target, encoded, entry.note, keyPhrases,
          encodedFollowUps,
        ])
      return nil
    }
  }

  /// 最終更新の新しい順の履歴。`limit` を渡すとその件数までにする
  public func entries(limit: Int? = nil) throws -> [TranslationHistoryEntry] {
    let limit = limit.map { max(0, $0) } ?? -1
    return try database.writer.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT entryID, createdAt, updatedAt, source, sourceLanguage, target, candidates, note,
            keyPhrases, followUps
          FROM translationHistory ORDER BY updatedAt DESC, id DESC LIMIT ?
          """,
        arguments: [limit]
      ).compactMap(Self.entry(from:))
    }
  }

  /// 履歴を1件消す。なければ何もしない
  public func remove(entry id: UUID) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM translationHistory WHERE entryID = ?", arguments: [id.uuidString])
    }
  }

  /// 保持期間を過ぎた履歴を消す（起動時に呼ぶ）。消した件数を返す
  @discardableResult
  public func removeExpired(retention: AskHistoryRetention, now: Date) throws -> Int {
    try database.writer.write { db in
      try Self.deleteExpired(db, retention: retention, now: now)
    }
  }

  /// 履歴をすべて消す（設定の「履歴を消す」）。
  ///
  /// 削除を書き込む前に全削除の世代を進め、それより前に始めた保存が後から書き込まれないようにする。
  /// 削除を書き込んだ同じ書き込みの中でもう一度進め、削除の途中で読んだ世代と一覧（消す前の行）を組にさせない
  /// （書き込みと読み込みは1つのキューで順に行うため、最後の世代を読んだ後の読み込みは削除の後になる）
  public func removeAll() throws {
    let removalGate = removalGate
    removalGate.advance()
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM translationHistory")
      removalGate.advance()
    }
  }

  @discardableResult
  private static func deleteExpired(_ db: Database, retention: AskHistoryRetention, now: Date)
    throws -> Int
  {
    try db.execute(
      sql: "DELETE FROM translationHistory WHERE updatedAt < ?",
      arguments: [retention.cutoff(at: now).timeIntervalSince1970])
    return db.changesCount
  }

  private static let encoder = JSONEncoder()

  private static func entry(from row: Row) -> TranslationHistoryEntry? {
    guard let id = UUID(uuidString: row["entryID"]),
      let json: String = row["candidates"],
      let candidates = try? JSONDecoder().decode(
        [TranslationHistoryEntry.Candidate].self, from: Data(json.utf8))
    else { return nil }
    // キーフレーズは表示を足すだけのため、読めなくても訳案は開き直せるよう空にする
    let keyPhrases =
      (row["keyPhrases"] as String?).flatMap {
        try? JSONDecoder().decode([TranslationHistoryEntry.KeyPhrase].self, from: Data($0.utf8))
      } ?? []
    // 続きの質問も表示を足すだけのため、読めなくても訳案は開き直せるよう空にする
    let followUps =
      (row["followUps"] as String?).flatMap {
        try? JSONDecoder().decode([TranslationHistoryEntry.FollowUp].self, from: Data($0.utf8))
      } ?? []
    return TranslationHistoryEntry(
      id: id, createdAt: Date(timeIntervalSince1970: row["createdAt"]),
      updatedAt: Date(timeIntervalSince1970: row["updatedAt"]), source: row["source"],
      sourceLanguage: row["sourceLanguage"], target: row["target"], candidates: candidates,
      note: row["note"], keyPhrases: keyPhrases, followUps: followUps)
  }
}

/// 履歴に残す1回の翻訳（TRN-12）。原文・訳案を持つため、記録・ログ出力しない（文字列表現・リフレクションでは本文を伏せる）
public struct TranslationHistoryEntry: Hashable, Sendable, Identifiable {
  /// 訳案1つ。トーンは翻訳の識別子（`natural`・`polite`・`casual`・`literal`）
  public struct Candidate: Hashable, Sendable, Codable {
    public let tone: String
    public let text: String

    public init(tone: String, text: String) {
      self.tone = tone
      self.text = text
    }
  }

  /// キーフレーズ（TRN-15）1つ。品詞は翻訳の識別子（`idiom`・`noun`・`verb` など）
  public struct KeyPhrase: Hashable, Sendable, Codable {
    public struct Meaning: Hashable, Sendable, Codable {
      public let partOfSpeech: String
      public let text: String

      public init(partOfSpeech: String, text: String) {
        self.partOfSpeech = partOfSpeech
        self.text = text
      }
    }

    public struct Example: Hashable, Sendable, Codable {
      public let sentence: String
      public let translation: String

      public init(sentence: String, translation: String) {
        self.sentence = sentence
        self.translation = translation
      }
    }

    public let phrase: String
    public let isFrequent: Bool
    public let pronunciation: String?
    public let meanings: [Meaning]
    public let example: Example?
    public let synonyms: [String]

    public init(
      phrase: String, isFrequent: Bool, pronunciation: String?, meanings: [Meaning],
      example: Example?, synonyms: [String]
    ) {
      self.phrase = phrase
      self.isFrequent = isFrequent
      self.pronunciation = pronunciation
      self.meanings = meanings
      self.example = example
      self.synonyms = synonyms
    }
  }

  /// 続きの質問（TRN-17）1往復。質問と、届いた回答（止めたときは届いた分）
  public struct FollowUp: Hashable, Sendable, Codable {
    public let question: String
    public let answer: String

    public init(question: String, answer: String) {
      self.question = question
      self.answer = answer
    }
  }

  public let id: UUID
  /// 翻訳を始めた時刻
  public let createdAt: Date
  /// 最後に保存した時刻。保存する前は `createdAt`
  public let updatedAt: Date
  /// 原文
  public let source: String
  /// 端末の中で判定した原文の言語（言語タグ）。判定できなければ `nil`
  public let sourceLanguage: String?
  /// 訳す先（言語タグ）
  public let target: String
  /// 訳案（表示する順）
  public let candidates: [Candidate]
  /// 短い解説
  public let note: String?
  /// キーフレーズ（TRN-15）。なければ空
  public let keyPhrases: [KeyPhrase]
  /// 続きの質問と回答（TRN-17）。聞いた順。なければ空
  public let followUps: [FollowUp]

  public init(
    id: UUID = UUID(), createdAt: Date, updatedAt: Date? = nil, source: String,
    sourceLanguage: String?, target: String, candidates: [Candidate], note: String?,
    keyPhrases: [KeyPhrase] = [], followUps: [FollowUp] = []
  ) {
    self.id = id
    self.createdAt = createdAt
    self.updatedAt = updatedAt ?? createdAt
    self.source = source
    self.sourceLanguage = sourceLanguage
    self.target = target
    self.candidates = candidates
    self.note = note
    self.keyPhrases = keyPhrases
    self.followUps = followUps
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには時刻と件数・文字数だけを出す
extension TranslationHistoryEntry: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationHistoryEntry(createdAt: \(createdAt.timeIntervalSince1970), "
      + "updatedAt: \(updatedAt.timeIntervalSince1970), sourceLength: \(source.count), "
      + "target: \(target), candidates: \(candidates.count), keyPhrases: \(keyPhrases.count), "
      + "followUps: \(followUps.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "createdAt": createdAt, "updatedAt": updatedAt, "sourceLength": source.count,
        "target": target, "candidates": candidates.count, "keyPhrases": keyPhrases.count,
        "followUps": followUps.count,
      ])
  }
}

extension TranslationHistoryEntry.Candidate: CustomStringConvertible, CustomReflectable {
  public var description: String { "Candidate(tone: \(tone), length: \(text.count))" }

  public var customMirror: Mirror {
    Mirror(self, children: ["tone": tone, "length": text.count])
  }
}

extension TranslationHistoryEntry.KeyPhrase: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "KeyPhrase(phraseLength: \(phrase.count), meanings: \(meanings.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["phraseLength": phrase.count, "meanings": meanings.count])
  }
}

extension TranslationHistoryEntry.KeyPhrase.Meaning: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Meaning(partOfSpeech: \(partOfSpeech), length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["partOfSpeech": partOfSpeech, "length": text.count])
  }
}

extension TranslationHistoryEntry.KeyPhrase.Example: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Example(sentenceLength: \(sentence.count), translationLength: \(translation.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self, children: ["sentenceLength": sentence.count, "translationLength": translation.count])
  }
}

extension TranslationHistoryEntry.FollowUp: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "FollowUp(questionLength: \(question.count), answerLength: \(answer.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["questionLength": question.count, "answerLength": answer.count])
  }
}

/// 翻訳の履歴に保存しなかった理由
public enum TranslationHistorySkipReason: Hashable, Sendable {
  /// 設定で履歴が無効
  case disabled
  /// 機密・除外アプリ・パスワード欄で始めた（判定できなかったときを含む）
  case sensitiveInput
  /// 原文か訳案がない
  case empty
  /// 翻訳を始めた後に、履歴を全削除した
  case removedAll
}
