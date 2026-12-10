import Foundation
import GRDB
import Testing
import UtterCore

@testable import UtterPersistence

/// 「気軽に聞く」の質問の履歴（ASK-08, #445）。一時ディレクトリのデータベースで確かめる（終わると消す）
struct AskHistoryStoreTests {
  private let temporary = TemporaryDirectory()
  private let databaseURL: URL
  private let store: AskHistoryStore
  private let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
  private static let day: TimeInterval = 24 * 60 * 60

  private static let editor = "com.example.editor"
  private static let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: editor))

  init() throws {
    databaseURL = temporary.url.appendingPathComponent("ask.sqlite")
    store = AskHistoryStore(database: try UtterDatabase.open(at: databaseURL))
  }

  private func conversation(
    id: UUID = UUID(), _ pairs: [(String, String)],
    attachments: [AskConversation.Turn.Attachment] = []
  ) -> AskConversation {
    AskConversation(
      id: id, startedAt: startedAt,
      turns: pairs.map {
        AskConversation.Turn(question: $0.0, attachments: attachments, answer: $0.1)
      })
  }

  @discardableResult
  private func record(
    _ conversation: AskConversation, after seconds: TimeInterval = 0, enabled: Bool = true,
    retention: AskHistoryRetention = .sevenDays, decision: SensitiveInputDecision = allowed,
    generation: InputHistoryRemovalGate.Generation? = nil
  ) throws -> AskHistorySkipReason? {
    try store.record(
      conversation, startDecision: decision, generation: generation ?? store.removalGate.current,
      now: startedAt.addingTimeInterval(seconds), historyEnabled: { enabled },
      retention: { retention })
  }

  @Test("ASK-08: 履歴が無効（既定）なら残さない")
  func doesNotRecordWhenDisabled() throws {
    #expect(try record(conversation([("要約して", "要約です")]), enabled: false) == .disabled)
    #expect(try store.conversations().isEmpty)
  }

  @Test(
    "ASK-04, ASK-08: 機密・除外アプリ・パスワード欄・判定できない前面で始めた会話は、設定を読まずに残さない",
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
      conversation([("質問", "回答")]), startDecision: decision,
      generation: store.removalGate.current, now: startedAt,
      historyEnabled: {
        Issue.record("機密入力では設定を読まない")
        return true
      }, retention: { .sevenDays })

    #expect(reason == .sensitiveInput)
    #expect(try store.conversations().isEmpty)
  }

  @Test("ASK-08: 質問がない会話は残さない")
  func doesNotRecordEmpty() throws {
    #expect(try record(conversation([])) == .empty)
    #expect(try record(conversation([("  \n", "回答")])) == .empty)
    #expect(try store.conversations().isEmpty)
  }

  @Test("ASK-06, ASK-08: 会話を保存し、添えた文を含めて読み戻す。続けて質問すると同じ会話を置き換える")
  func recordsAndReplacesConversation() throws {
    let id = UUID()
    let attachment = AskConversation.Turn.Attachment(kind: .selection, text: "選んだ文")
    #expect(try record(conversation(id: id, [("要約して", "要約です")], attachments: [attachment])) == nil)
    #expect(
      try record(
        conversation(id: id, [("要約して", "要約です"), ("もっと短く", "短い要約")], attachments: [attachment]),
        after: 60) == nil)

    let saved = try store.conversations()
    #expect(saved.count == 1)
    let first = try #require(saved.first)
    #expect(first.id == id)
    #expect(first.startedAt == startedAt)
    #expect(first.updatedAt == startedAt.addingTimeInterval(60))
    #expect(first.turns.map(\.question) == ["要約して", "もっと短く"])
    #expect(first.turns.map(\.answer) == ["要約です", "短い要約"])
    #expect(first.turns.first?.attachments == [attachment])
  }

  @Test("ASK-08: 最終更新の新しい順に並べ、質問と回答で探す（添えた文では探さない）")
  func searchesQuestionsAndAnswers() throws {
    let older = conversation([("翻訳の言い方", "こう言います")])
    let newer = conversation(
      [("返事を考えて", "了解です")],
      attachments: [.init(kind: .clipboard, text: "会議の議事録")])
    try record(older)
    try record(newer, after: 10)

    #expect(try store.conversations().map(\.id) == [newer.id, older.id])
    #expect(try store.conversations(matching: "了解").map(\.id) == [newer.id])
    #expect(try store.conversations(matching: "言い方").map(\.id) == [older.id])
    #expect(try store.conversations(matching: "議事録").isEmpty)
    #expect(try store.conversations(matching: "  ").count == 2)
    #expect(try store.conversations(limit: 1).map(\.id) == [newer.id])
    // LIKE の特殊文字は文字どおりに探す
    #expect(try store.conversations(matching: "%").isEmpty)
  }

  @Test("ASK-08: 1件消す・すべて消す")
  func removes() throws {
    let first = conversation([("一", "1")])
    let second = conversation([("二", "2")])
    try record(first)
    try record(second)

    try store.remove(conversation: first.id)
    #expect(try store.conversations().map(\.id) == [second.id])
    try store.removeAll()
    #expect(try store.conversations().isEmpty)
  }

  @Test("ASK-08: 全削除の前に始めた会話は、全削除の後に残さない")
  func doesNotRecordAfterRemoveAll() throws {
    let generation = store.removalGate.current
    try store.removeAll()

    #expect(try record(conversation([("質問", "回答")]), generation: generation) == .removedAll)
    #expect(try store.conversations().isEmpty)
    #expect(try record(conversation([("質問", "回答")])) == nil)
  }

  @Test("ASK-08: 保持期間を過ぎた履歴は、保存の前と起動時に消す")
  func removesExpired() throws {
    let old = conversation([("古い", "回答")])
    try record(old)
    // 7日ちょうどは残す
    let recent = conversation([("最近", "回答")])
    try record(recent, after: 7 * Self.day)
    #expect(try store.conversations().count == 2)

    // 保存の前に、7日を過ぎた（最終更新が古い）履歴を消す
    let new = conversation([("新しい", "回答")])
    try record(new, after: 7 * Self.day + 1)
    #expect(Set(try store.conversations().map(\.id)) == [recent.id, new.id])

    // 起動時の削除
    #expect(
      try store.removeExpired(
        retention: .oneDay, now: startedAt.addingTimeInterval(8 * Self.day + 2))
        == 2)
    #expect(try store.conversations().isEmpty)
  }

  @Test("ASK-08: 保持期間は既定7日で、日数は経過時間で数える")
  func retention() {
    #expect(AskHistoryRetention.default == .sevenDays)
    #expect(AskHistoryRetention.allCases.map(\.days) == [1, 7, 30])
    #expect(
      AskHistoryRetention.sevenDays.cutoff(at: startedAt)
        == startedAt.addingTimeInterval(-7 * Self.day))
  }

  @Test("ASK-08: 保存した履歴はファイルを開き直しても読め、消した履歴は開き直しても戻らない")
  func persistsAcrossReopen() throws {
    // 同じファイルを2つの接続で開かないよう、このテストだけ別のファイルを使い、最初の接続を手放してから開き直す
    let url = temporary.url.appendingPathComponent("reopen.sqlite")
    let kept = conversation([("残す質問", "残す回答")])
    let removed = conversation([("消す質問", "消す回答")])
    do {
      let first = AskHistoryStore(database: try UtterDatabase.open(at: url))
      for (index, value) in [kept, removed].enumerated() {
        try first.record(
          value, startDecision: Self.allowed, generation: first.removalGate.current,
          now: startedAt.addingTimeInterval(TimeInterval(index)), historyEnabled: { true },
          retention: { .sevenDays })
      }
      try first.remove(conversation: removed.id)
    }

    let reopened = AskHistoryStore(database: try UtterDatabase.open(at: url))
    #expect(try reopened.conversations().map(\.id) == [kept.id])
    #expect(try reopened.conversations(matching: "残す").first?.turns == kept.turns)
    #expect(try reopened.conversations(matching: "消す").isEmpty)
  }

  @Test("ASK-08, 7章: 文字列表現とリフレクションに本文を出さない")
  func redactsText() {
    let value = conversation(
      [("秘密の質問", "秘密の回答")], attachments: [.init(kind: .selection, text: "秘密の選択")])
    let turn = value.turns[0]
    let attachment = turn.attachments[0]
    let subjects: [Any] = [value, turn, attachment]
    var outputs = [String(describing: value.turns), String(describing: turn.attachments)]
    for subject in subjects {
      var dumped = ""
      dump(subject, to: &dumped)
      outputs += [
        String(describing: subject), String(reflecting: subject),
        "\(Mirror(reflecting: subject).children.map(\.value))", dumped,
      ]
    }
    for output in outputs {
      #expect(!output.contains("秘密"))
    }
  }

  @Test("ASK-08: 移行で質問の履歴の表を足し、既存の表はそのまま")
  func migration() throws {
    let url = temporary.url.appendingPathComponent("before-v6.sqlite")
    do {
      let queue = try DatabaseQueue(path: url.path)
      try UtterDatabase.migrator.migrate(queue, upTo: "v5")
      try queue.write { db in
        try db.execute(sql: "INSERT INTO dictionaryTerm (spelling) VALUES ('utter')")
      }
    }
    let migrated = try UtterDatabase.open(at: url)
    let (hasTable, spelling) = try migrated.writer.read { db in
      (
        try db.tableExists("askHistory"),
        try String.fetchOne(db, sql: "SELECT spelling FROM dictionaryTerm")
      )
    }
    #expect(hasTable)
    #expect(spelling == "utter")
  }
}
