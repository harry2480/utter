import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// テストごとに専用の suite を使い、終わったら消す
private final class RetentionTestDefaults {
  let suiteName: String
  let defaults: UserDefaults

  init() throws {
    suiteName = "utter.tests.InputHistoryScreenModelRetention.\(UUID().uuidString)"
    defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
  }

  deinit {
    defaults.removePersistentDomain(forName: suiteName)
  }
}

/// 入力履歴の画面の検索と保存期間（iOS-HIST-03, iAC-19）。macOS は別の設定（既定は無期限）を使うことも確かめる
@MainActor
struct InputHistoryScreenModelRetentionTests {
  private let suite: RetentionTestDefaults
  private let settingsStore: AppSettingsStore
  private let database: UtterDatabase
  private let historyStore: InputHistoryStore
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private static let day: TimeInterval = 24 * 60 * 60

  init() throws {
    suite = try RetentionTestDefaults()
    settingsStore = AppSettingsStore(defaults: suite.defaults)
    database = try UtterDatabase.inMemory()
    historyStore = InputHistoryStore(database: database)
  }

  private func makeModel(
    retentionKey: WritableKeyPath<AppSettings, InputHistoryRetention> = \.historyRetention
  ) -> InputHistoryScreenModel {
    let now = now
    return InputHistoryScreenModel(
      settingsStore: settingsStore, historyStore: historyStore,
      retentionKey: retentionKey, now: { now })
  }

  private func save(_ text: String, raw: String? = nil, daysAgo: Double = 0) throws {
    try historyStore.record(
      text, rawText: raw, refinementOutcome: .refined, session: SessionID(),
      at: now.addingTimeInterval(-daysAgo * Self.day), generation: historyStore.removalGate.current,
      historyEnabled: { true })
  }

  private func enableHistory(retention: InputHistoryRetention = .default) throws {
    var settings = settingsStore.load()
    settings.historyEnabled = true
    settings.historyRetention = retention
    try settingsStore.save(settings)
  }

  @Test("iOS-HIST-03: 開いたときに保存期間（既定30日）を過ぎた履歴を消し、残りを新しい順に出す")
  func loadRemovesExpiredEntries() async throws {
    try enableHistory()
    try save("40日前", daysAgo: 40)
    try save("10日前", daysAgo: 10)
    try save("今日")
    let model = makeModel()

    await model.open()

    #expect(model.retention == .thirtyDays)
    #expect(model.entries.map(\.text) == ["今日", "10日前"])
    #expect(try historyStore.entries().count == 2)
  }

  @Test("iOS-HIST-03: 保存期間を短くすると、設定に保存し、過ぎた履歴をすぐ消す。無期限なら消さない")
  func changingRetentionRemovesExpiredEntries() async throws {
    try enableHistory(retention: .unlimited)
    try save("100日前", daysAgo: 100)
    try save("10日前", daysAgo: 10)
    let model = makeModel()
    await model.open()
    #expect(model.entries.count == 2)

    await model.setRetention(.sevenDays)

    #expect(settingsStore.load().historyRetention == .sevenDays)
    #expect(model.retention == .sevenDays)
    #expect(model.entries.isEmpty)
    #expect(try historyStore.entries().isEmpty)
    #expect(model.failure == nil)
  }

  @Test("iOS-HIST-03: 検索語で一覧を絞り、閉じたら検索語を手放す")
  func searchFiltersEntries() async throws {
    try enableHistory()
    try save("明日の会議", raw: "あしたのかいぎ")
    try save("買い物", raw: "かいもの")
    let model = makeModel()
    await model.open()

    await model.search("かいぎ")
    #expect(model.query == "かいぎ")
    #expect(model.entries.map(\.text) == ["明日の会議"])

    await model.search("")
    #expect(model.entries.count == 2)

    await model.search("会議")
    model.close()
    #expect(model.query.isEmpty)
    #expect(model.entries.isEmpty)
    #expect(model.retention == nil)
  }

  @Test("iOS-HIST-03: 期間で消せなくても一覧は読み込み、期間を過ぎた本文は出さず、削除の失敗の文言も出さない")
  func loadsEvenWhenExpiredEntriesCannotBeRemoved() async throws {
    try enableHistory()
    try save("40日前", daysAgo: 40)
    try save("今日")
    // 削除だけを失敗させる
    try await database.writer.write { db in
      try db.execute(
        sql: """
          CREATE TRIGGER failDelete BEFORE DELETE ON inputHistory
          BEGIN SELECT RAISE(ABORT, 'test'); END
          """)
    }
    let model = makeModel()

    await model.open()

    #expect(model.phase == .enabled)
    #expect(model.entries.map(\.text) == ["今日"])
    #expect(model.failure == nil)
    #expect(try historyStore.entries().count == 2)

    // 検索・個別削除の後の読み直しでも、期間を過ぎた本文は出さない
    await model.search("")
    #expect(model.entries.map(\.text) == ["今日"])
    await model.search("40日")
    #expect(model.entries.isEmpty)
    await model.search("")
    await model.remove(session: SessionID())
    #expect(model.entries.map(\.text) == ["今日"])
  }

  @Test("iOS-HIST-03: 閉じた後に始まった読み込み・検索は、本文を読み込まない")
  func loadAfterCloseDoesNotReadEntries() async throws {
    try enableHistory()
    try save("本文")
    let model = makeModel()
    await model.open()
    #expect(model.entries.count == 1)

    model.close()
    await model.load()
    await model.search("本文")

    #expect(model.phase == .closed)
    #expect(model.entries.isEmpty)
    #expect(model.retention == nil)
    #expect(model.query.isEmpty)
  }

  @Test("7章: macOS の保存期間は別の設定で、iOS 用の30日が保存されていても消さず、期間を選んだときだけ消す")
  func macOSUsesOwnRetention() async throws {
    try enableHistory(retention: .thirtyDays)
    try save("100日前", daysAgo: 100)
    try save("今日")
    let model = makeModel(retentionKey: \.macHistoryRetention)

    await model.open()
    #expect(model.retention == .unlimited)
    #expect(model.entries.map(\.text) == ["今日", "100日前"])

    await model.setRetention(.ninetyDays)
    #expect(model.retention == .ninetyDays)
    #expect(try historyStore.entries().map(\.text) == ["今日"])
    #expect(settingsStore.load().macHistoryRetention == .ninetyDays)
    #expect(settingsStore.load().historyRetention == .thirtyDays)
  }
}
