import Foundation
import GRDB
import UtterCore

/// 「気軽に聞く」の質問の履歴の保存層（ASK-08, 7章, #445）。
///
/// 履歴は既定で残さず、設定（`AppSettings.askHistoryEnabled`）が有効なときだけ端末の中に保存する。同期しない。
/// 1つの会話につき1件で、続けて質問するたびに同じ会話を保存し直す（やり取りを置き換え、最終更新を新しくする）。
/// - 機密・除外アプリ・パスワード欄を前面にして始めた会話（判定できなかったときを含む）は残さない
/// - 保存の前に、保持期間（`AskHistoryRetention`）を過ぎた履歴を消す。起動時は `removeExpired` を呼ぶ
/// - 履歴を無効にするときは、設定を先に無効にしてから、利用者が消すと選んだら `removeAll()` を呼ぶ。
///   `record` は設定を書き込みの中で読むため、無効にする前に始まった保存も無効にした後に書き込まれない。
///   有効のまま全削除したときも、全削除の前に始めた保存（`removalGate` の世代が古い）は書き込まない
/// - 本文はログ・統計に出さない。削除した本文がファイルに残らないよう、`UtterDatabase` は削除した領域を上書きする設定で開く
public struct AskHistoryStore: Sendable {
  private let database: UtterDatabase
  /// 全削除の世代。保存とパネル・設定の全削除で同じものを共有する
  public let removalGate: InputHistoryRemovalGate

  public init(
    database: UtterDatabase, removalGate: InputHistoryRemovalGate = InputHistoryRemovalGate()
  ) {
    self.database = database
    self.removalGate = removalGate
  }

  /// 会話を履歴に保存する。保存しなかった理由を返し、保存したら `nil` を返す。
  ///
  /// - Parameters:
  ///   - conversation: 保存する会話。やり取りが空・質問がすべて空なら保存しない
  ///   - startDecision: 会話を始めた（パネルを開いた）ときの前面の判定。機密入力なら保存しない
  ///   - generation: 会話を始めた時点の全削除の世代（`removalGate.current`）。これより後に全削除していれば保存しない
  ///   - now: 保存する時刻。会話の最終更新にし、保持期間の判定にも使う
  ///   - historyEnabled: 設定で履歴が有効か。無効化との順序を保つため、書き込みの中で最新の設定を読む
  ///   - retention: 保持期間。書き込みの中で最新の設定を読み、過ぎた履歴を保存の前に消す
  @discardableResult
  public func record(
    _ conversation: AskConversation,
    startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation,
    now: Date,
    historyEnabled: @Sendable () -> Bool,
    retention: @Sendable () -> AskHistoryRetention
  ) throws -> AskHistorySkipReason? {
    guard startDecision.allowsHistory else { return .sensitiveInput }
    guard conversation.turns.contains(where: { !$0.question.allSatisfy(\.isWhitespace) }) else {
      return .empty
    }
    let turns = try Self.encoder.encode(conversation.turns)
    let removalGate = removalGate
    return try database.writer.write { db in
      guard historyEnabled() else { return .disabled }
      guard removalGate.current == generation else { return .removedAll }
      try Self.deleteExpired(db, retention: retention(), now: now)
      try db.execute(
        sql: """
          INSERT OR REPLACE INTO askHistory (conversationID, startedAt, updatedAt, turns, searchText)
          VALUES (?, ?, ?, ?, ?)
          """,
        arguments: [
          conversation.id.uuidString, conversation.startedAt.timeIntervalSince1970,
          now.timeIntervalSince1970, String(decoding: turns, as: UTF8.self),
          Self.searchText(of: conversation.turns),
        ])
      return nil
    }
  }

  /// 最終更新の新しい順の履歴のうち、質問か回答に `query` を含むもの。
  ///
  /// `query` は文字どおりに探す（`%` `_` `\` も普通の文字として扱う）。前後の空白を除いて空なら、すべてを返す。
  /// 添えた選択テキスト・クリップボードは探さない。`limit` を渡すとその件数までにする
  public func conversations(matching query: String? = nil, limit: Int? = nil) throws
    -> [AskConversation]
  {
    let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let limit = limit.map { max(0, $0) } ?? -1
    return try database.writer.read { db in
      let columns = "conversationID, startedAt, updatedAt, turns"
      let order = "ORDER BY updatedAt DESC, id DESC LIMIT ?"
      let rows: [Row]
      if trimmed.isEmpty {
        rows = try Row.fetchAll(
          db, sql: "SELECT \(columns) FROM askHistory \(order)", arguments: [limit])
      } else {
        rows = try Row.fetchAll(
          db,
          sql: "SELECT \(columns) FROM askHistory WHERE searchText LIKE ? ESCAPE '\\' \(order)",
          arguments: ["%" + InputHistoryStore.escapedForLike(trimmed) + "%", limit])
      }
      return rows.compactMap(Self.conversation(from:))
    }
  }

  /// 会話の履歴を1件消す。なければ何もしない
  public func remove(conversation id: UUID) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "DELETE FROM askHistory WHERE conversationID = ?", arguments: [id.uuidString])
    }
  }

  /// 保持期間を過ぎた履歴を消す（起動時に呼ぶ）。消した件数を返す
  @discardableResult
  public func removeExpired(retention: AskHistoryRetention, now: Date) throws -> Int {
    try database.writer.write { db in
      try Self.deleteExpired(db, retention: retention, now: now)
    }
  }

  /// 履歴をすべて消す。履歴を無効にして消すと選んだとき、利用者が消去を選んだときに使う。
  ///
  /// 削除を書き込む前に全削除の世代を進め、それより前に始めた保存が後から書き込まれないようにする
  public func removeAll() throws {
    removalGate.advance()
    try database.writer.write { db in
      try db.execute(sql: "DELETE FROM askHistory")
    }
  }

  @discardableResult
  private static func deleteExpired(_ db: Database, retention: AskHistoryRetention, now: Date)
    throws -> Int
  {
    try db.execute(
      sql: "DELETE FROM askHistory WHERE updatedAt < ?",
      arguments: [retention.cutoff(at: now).timeIntervalSince1970])
    return db.changesCount
  }

  /// 探すための文。質問と回答を改行でつなぐ（添えた文は含めない）
  static func searchText(of turns: [AskConversation.Turn]) -> String {
    turns.flatMap { [$0.question, $0.answer] }.joined(separator: "\n")
  }

  private static let encoder = JSONEncoder()

  private static func conversation(from row: Row) -> AskConversation? {
    guard let id = UUID(uuidString: row["conversationID"]),
      let json: String = row["turns"],
      let turns = try? JSONDecoder().decode([AskConversation.Turn].self, from: Data(json.utf8))
    else { return nil }
    return AskConversation(
      id: id, startedAt: Date(timeIntervalSince1970: row["startedAt"]),
      updatedAt: Date(timeIntervalSince1970: row["updatedAt"]), turns: turns)
  }
}

/// 質問の会話（ASK-06, ASK-08）。パネルを開いてから閉じるまでのやり取り
public struct AskConversation: Hashable, Sendable {
  /// 1往復のやり取り
  public struct Turn: Hashable, Sendable, Codable {
    /// 添えた文の種類
    public enum AttachmentKind: String, Hashable, Sendable, Codable {
      case selection
      case clipboard
    }

    /// 添えた文
    public struct Attachment: Hashable, Sendable, Codable {
      public let kind: AttachmentKind
      public let text: String

      public init(kind: AttachmentKind, text: String) {
        self.kind = kind
        self.text = text
      }
    }

    public let question: String
    public let attachments: [Attachment]
    /// 回答。止めたときは届いた分
    public let answer: String

    public init(question: String, attachments: [Attachment] = [], answer: String) {
      self.question = question
      self.attachments = attachments
      self.answer = answer
    }
  }

  public let id: UUID
  /// 会話を始めた時刻
  public let startedAt: Date
  /// 最後に保存した時刻。保存する前は `startedAt`
  public let updatedAt: Date
  public let turns: [Turn]

  public init(id: UUID = UUID(), startedAt: Date, updatedAt: Date? = nil, turns: [Turn]) {
    self.id = id
    self.startedAt = startedAt
    self.updatedAt = updatedAt ?? startedAt
    self.turns = turns
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには時刻と件数・文字数だけを出す
extension AskConversation: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "AskConversation(startedAt: \(startedAt.timeIntervalSince1970), updatedAt: \(updatedAt.timeIntervalSince1970), turns: \(turns.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "startedAt": startedAt, "updatedAt": updatedAt, "turns": turns.count,
      ])
  }
}

extension AskConversation.Turn: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Turn(questionLength: \(question.count), attachments: \(attachments.count), answerLength: \(answer.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "questionLength": question.count, "attachments": attachments.count,
        "answerLength": answer.count,
      ])
  }
}

extension AskConversation.Turn.Attachment: CustomStringConvertible, CustomReflectable {
  public var description: String { "Attachment(kind: \(kind.rawValue), length: \(text.count))" }

  public var customMirror: Mirror {
    Mirror(self, children: ["kind": kind, "length": text.count])
  }
}

/// 質問の履歴に保存しなかった理由
public enum AskHistorySkipReason: Hashable, Sendable {
  /// 設定で履歴が無効（既定）
  case disabled
  /// 機密・除外アプリ・パスワード欄を前面にして始めた（判定できなかったときを含む）
  case sensitiveInput
  /// 質問がない
  case empty
  /// 会話を始めた後に、履歴を全削除した
  case removedAll
}

/// 質問の履歴の保持期間（ASK-08）。既定は7日。
///
/// 保存値は rawValue で、知らない値・読めない値は既定の7日に倒す。無期限は設けない（期限で必ず消す）
public enum AskHistoryRetention: String, Codable, Hashable, Sendable, CaseIterable {
  case oneDay
  case sevenDays
  case thirtyDays

  public static let `default`: AskHistoryRetention = .sevenDays

  /// 保存する日数
  public var days: Int {
    switch self {
    case .oneDay: 1
    case .sevenDays: 7
    case .thirtyDays: 30
    }
  }

  /// `now` の時点で、最終更新がこれより前の履歴を消す境目。暦の日ではなく経過時間（日数 × 24時間）で数える
  public func cutoff(at now: Date) -> Date {
    now.addingTimeInterval(-TimeInterval(days) * 24 * 60 * 60)
  }
}
