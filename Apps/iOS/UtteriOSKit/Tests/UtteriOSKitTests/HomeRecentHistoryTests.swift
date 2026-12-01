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

  @Test("履歴がオフなら読まない（nil）。オンなら新しい順に上限まで、保存期間を過ぎた件は出さない")
  func recentEntries() async throws {
    let history = makeHistory()
    #expect(await history.recentEntries(limit: 10) == nil)

    var settings = settingsStore.load()
    settings.historyEnabled = true
    settings.historyRetention = .sevenDays
    try settingsStore.save(settings)
    history.resultSecured(
      candidate("古い", at: clock.now.addingTimeInterval(-8 * 86_400)), waitsForInsertion: false)
    history.resultSecured(
      candidate("一", at: clock.now.addingTimeInterval(-60)), waitsForInsertion: false)
    history.resultSecured(candidate("二", at: clock.now), waitsForInsertion: false)

    let entries = try #require(await history.recentEntries(limit: 10))
    #expect(entries.map(\.text) == ["二", "一"])
    #expect(try #require(await history.recentEntries(limit: 1)).map(\.text) == ["二"])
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
