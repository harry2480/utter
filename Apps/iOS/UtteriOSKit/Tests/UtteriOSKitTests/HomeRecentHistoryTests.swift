import Foundation
import Testing
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// ホームに出す直近の履歴（#298）。入力履歴の画面のモデルを共有せずに読む
@MainActor
struct HomeRecentHistoryTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let opener: InputHistoryDatabaseOpener
  private let clock = TestDate(Date(timeIntervalSince1970: 1_800_000_000))

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    opener = InputHistoryDatabaseOpener(directory: directory.url.appending(path: "History"))
  }

  private func makeHistory() -> MainAppInputHistory {
    let suiteName = temporaryDefaults.suiteName
    let opener = opener
    let clock = clock
    return MainAppInputHistory(
      settingsStore: settingsStore,
      loadSettings: { AppSettingsStore(defaults: UserDefaults(suiteName: suiteName)!).load() },
      database: { try opener.database() }, sharedResults: nil, receipts: nil,
      now: { clock.now })
  }

  private func candidate(_ text: String, at date: Date) -> InputHistoryCandidate {
    InputHistoryCandidate(
      sessionID: SessionID(), text: text, rawText: nil, refinementOutcome: .refined,
      securedAt: date)
  }

  private func entries(_ result: MainAppInputHistory.RecentEntries) -> [String]? {
    guard case .loaded(let entries) = result else { return nil }
    return entries.map(\.text)
  }

  @Test("履歴がオフなら読まない（disabled）。オンなら新しい順に上限まで")
  func recentEntries() async throws {
    let history = makeHistory()
    #expect(await history.recentEntries(limit: 10) == .disabled)

    var settings = settingsStore.load()
    settings.historyEnabled = true
    try settingsStore.save(settings)
    history.resultSecured(
      candidate("一", at: clock.now.addingTimeInterval(-60)), waitsForInsertion: false)
    history.resultSecured(candidate("二", at: clock.now), waitsForInsertion: false)

    #expect(entries(await history.recentEntries(limit: 10)) == ["二", "一"])
    #expect(entries(await history.recentEntries(limit: 1)) == ["二"])
  }

  @Test("保存した後に保存期間を短くすると、読むときに期間を過ぎた件を除く")
  func filtersExpiredEntriesWhenReading() async throws {
    let history = makeHistory()
    var settings = settingsStore.load()
    settings.historyEnabled = true
    settings.historyRetention = .ninetyDays
    try settingsStore.save(settings)
    history.resultSecured(
      candidate("古い", at: clock.now.addingTimeInterval(-8 * 86_400)), waitsForInsertion: false)
    history.resultSecured(candidate("新しい", at: clock.now), waitsForInsertion: false)
    await history.waitForWrites()
    #expect(entries(await history.recentEntries(limit: 10)) == ["新しい", "古い"])

    // 保存期間を短くしただけでは消さない（消すのは起動時と次の保存の前）。読むときに除く
    settings.historyRetention = .sevenDays
    try settingsStore.save(settings)
    await history.waitForWrites()
    #expect(entries(await history.recentEntries(limit: 10)) == ["新しい"])
  }

  @Test("データベースを開けなければ、空の一覧ではなく読み込みの失敗を返す")
  func reportsFailure() async throws {
    struct OpenFailure: Error {}
    var settings = settingsStore.load()
    settings.historyEnabled = true
    try settingsStore.save(settings)
    let suiteName = temporaryDefaults.suiteName
    let clock = clock
    let history = MainAppInputHistory(
      settingsStore: settingsStore,
      loadSettings: { AppSettingsStore(defaults: UserDefaults(suiteName: suiteName)!).load() },
      database: { throw OpenFailure() }, sharedResults: nil, receipts: nil,
      now: { clock.now })
    #expect(await history.recentEntries(limit: 10) == .failed)
  }

  @Test("入力履歴の画面を開いたままでも、ホームの読み込みは画面の一覧を変えない")
  func doesNotTouchScreenModel() async throws {
    var settings = settingsStore.load()
    settings.historyEnabled = true
    try settingsStore.save(settings)
    let history = makeHistory()
    history.resultSecured(candidate("一", at: clock.now), waitsForInsertion: false)
    await history.waitForWrites()
    let screen = try await history.screenModel()
    await screen.open()
    #expect(screen.entries.count == 1)
    _ = await history.recentEntries(limit: 10)
    #expect(screen.entries.count == 1)
    #expect(screen.phase == .enabled)
  }
}
