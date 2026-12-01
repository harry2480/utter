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

/// 入力履歴の画面の検索と保存期間（iOS-HIST-03, iAC-19）。macOS（保存期間を扱わない）が今までどおりであることも確かめる
@MainActor
struct InputHistoryScreenModelRetentionTests {
  private let suite: RetentionTestDefaults
  private let settingsStore: AppSettingsStore
  private let historyStore: InputHistoryStore
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private static let day: TimeInterval = 24 * 60 * 60

  init() throws {
    suite = try RetentionTestDefaults()
    settingsStore = AppSettingsStore(defaults: suite.defaults)
    historyStore = InputHistoryStore(database: try UtterDatabase.inMemory())
  }

  private func makeModel(managesRetention: Bool) -> InputHistoryScreenModel {
    let now = now
    return InputHistoryScreenModel(
      settingsStore: settingsStore, historyStore: historyStore,
      managesRetention: managesRetention, now: { now })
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
    let model = makeModel(managesRetention: true)

    await model.load()

    #expect(model.retention == .thirtyDays)
    #expect(model.entries.map(\.text) == ["今日", "10日前"])
    #expect(try historyStore.entries().count == 2)
  }

  @Test("iOS-HIST-03: 保存期間を短くすると、設定に保存し、過ぎた履歴をすぐ消す。無期限なら消さない")
  func changingRetentionRemovesExpiredEntries() async throws {
    try enableHistory(retention: .unlimited)
    try save("100日前", daysAgo: 100)
    try save("10日前", daysAgo: 10)
    let model = makeModel(managesRetention: true)
    await model.load()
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
    let model = makeModel(managesRetention: true)
    await model.load()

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

  @Test("iOS-HIST-01: オフにすると全部消え、オフの間は検索しても一覧を出さない")
  func disablingRemovesEverything() async throws {
    try enableHistory()
    try save("一件目")
    let model = makeModel(managesRetention: true)
    await model.load()

    await model.disable()
    await model.search("一件目")

    #expect(model.phase == .disabled)
    #expect(model.entries.isEmpty)
    #expect(try historyStore.entries().isEmpty)
    #expect(settingsStore.load().historyEnabled == false)
  }

  @Test("iOS-HIST-03: 全削除の後は、全削除より前に確保した結果を書き込まない")
  func removeAllBlocksEarlierResults() async throws {
    try enableHistory()
    let model = makeModel(managesRetention: true)
    await model.load()
    let securedBefore = historyStore.removalGate.current

    await model.removeAll()

    let reason = try historyStore.record(
      "確保の後に全削除した文", rawText: nil, refinementOutcome: .refined, session: SessionID(),
      at: now, generation: securedBefore, historyEnabled: { true })
    #expect(reason == .removedAll)
    #expect(try historyStore.entries().isEmpty)
    #expect(model.phase == .enabled)
  }

  @Test("7章: 保存期間を扱わない画面（macOS）は、期間を過ぎた履歴も消さず、期間の変更も受け付けない")
  func macOSKeepsHistoryRegardlessOfRetention() async throws {
    try enableHistory(retention: .sevenDays)
    try save("100日前", daysAgo: 100)
    let model = makeModel(managesRetention: false)

    await model.load()
    await model.setRetention(.sevenDays)

    #expect(model.retention == nil)
    #expect(model.entries.map(\.text) == ["100日前"])
    #expect(try historyStore.entries().count == 1)
  }
}
