import Foundation
import Testing
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// キーボードに出す最近の履歴の書き出し（iOS-HIST-04, iAC-20, #294）
@MainActor
struct KeyboardRecentHistoryPublisherTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let opener: InputHistoryDatabaseOpener
  private let store: KeyboardRecentHistoryStore
  private let clock = TestDate(Date(timeIntervalSince1970: 1_800_000_000))

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    opener = InputHistoryDatabaseOpener(directory: directory.url.appending(path: "History"))
    store = KeyboardRecentHistoryStore(directory: directory.url.appending(path: "Keyboard"))
  }

  private func makeHistory() -> MainAppInputHistory {
    let suiteName = temporaryDefaults.suiteName
    let opener = opener
    let clock = clock
    let loadSettings: @Sendable () -> AppSettings = {
      AppSettingsStore(defaults: UserDefaults(suiteName: suiteName)!).load()
    }
    return MainAppInputHistory(
      settingsStore: settingsStore, loadSettings: loadSettings,
      database: { try opener.database() }, sharedResults: nil, receipts: nil,
      now: { clock.now },
      keyboardHistory: KeyboardRecentHistoryPublisher(
        loadSettings: loadSettings, database: { try opener.database() }, store: store,
        now: { clock.now }))
  }

  private func setSettings(history: Bool, keyboard: Bool) throws {
    var settings = settingsStore.load()
    settings.historyEnabled = history
    settings.keyboardHistoryEnabled = keyboard
    try settingsStore.save(settings)
  }

  private func candidate(
    _ text: String, outcome: InputHistoryRefinementOutcome = .refined
  ) -> InputHistoryCandidate {
    InputHistoryCandidate(
      sessionID: SessionID(), text: text, rawText: "えーと" + text, refinementOutcome: outcome,
      securedAt: clock.now)
  }

  @Test("オンなら保存のたびに整形後の文だけを書き、認識したままの文・整形できなかった履歴は書かない")
  func writesRefinedOnSave() async throws {
    try setSettings(history: true, keyboard: true)
    let history = makeHistory()
    history.resultSecured(candidate("整形した文"), waitsForInsertion: false)
    history.resultSecured(candidate("整形できなかった", outcome: .notRefined), waitsForInsertion: false)
    await history.waitForWrites()
    let written = try #require(try await store.load())
    #expect(written.entries.map(\.text) == ["整形した文"])
    #expect(written.entries.first?.expiresAt == clock.now.addingTimeInterval(30 * 24 * 60 * 60))
  }

  @Test("「キーボードに履歴を出す」がオフならファイルを書かず、残っていれば消す")
  func deletesWhenOff() async throws {
    try await store.replace([
      .init(sessionID: SessionID(), createdAt: clock.now, expiresAt: nil, text: "古い")
    ])
    try setSettings(history: true, keyboard: false)
    let history = makeHistory()
    history.resultSecured(candidate("整形した文"), waitsForInsertion: false)
    await history.waitForWrites()
    #expect(try await store.load() == nil)
  }

  @Test("画面で消す・全削除・履歴をオフにするたびに書き直す（オフでは消す）")
  func rewritesOnScreenOperations() async throws {
    try setSettings(history: true, keyboard: true)
    let history = makeHistory()
    let first = candidate("一つ目")
    history.resultSecured(first, waitsForInsertion: false)
    history.resultSecured(candidate("二つ目"), waitsForInsertion: false)
    await history.waitForWrites()
    #expect(try await store.load()?.entries.count == 2)

    let model = try await history.screenModel()
    await model.open()
    await model.remove(session: first.sessionID)
    await history.waitForWrites()
    #expect(try await store.load()?.entries.map(\.text) == ["二つ目"])

    await model.removeAll()
    await history.waitForWrites()
    #expect(try await store.load()?.entries.isEmpty == true)

    await model.disable()
    await history.waitForWrites()
    #expect(try await store.load() == nil)
    #expect(!settingsStore.load().keyboardHistoryEnabled)
  }

  @Test("保存期間を変えると、期限を付け直して書き直す")
  func rewritesOnRetentionChange() async throws {
    try setSettings(history: true, keyboard: true)
    let history = makeHistory()
    history.resultSecured(candidate("一つ目"), waitsForInsertion: false)
    await history.waitForWrites()
    let model = try await history.screenModel()
    await model.open()
    await model.setRetention(.unlimited)
    await history.waitForWrites()
    #expect(try await store.load()?.entries.first?.expiresAt == nil)
  }

  @Test("オンで書き直した直後にオフにすると、最後はファイルがない（受け付けた順に書く）")
  func lastRefreshWins() async throws {
    try setSettings(history: true, keyboard: true)
    let history = makeHistory()
    history.resultSecured(candidate("一つ目"), waitsForInsertion: false)
    try setSettings(history: true, keyboard: false)
    history.refreshKeyboardHistory()
    await history.waitForWrites()
    #expect(try await store.load() == nil)
  }

  @Test("起動時の整理でも書き直す")
  func rewritesOnLaunch() async throws {
    try setSettings(history: true, keyboard: true)
    let history = makeHistory()
    await history.removeExpired()
    await history.waitForWrites()
    #expect(try await store.load()?.entries.isEmpty == true)
  }
}
