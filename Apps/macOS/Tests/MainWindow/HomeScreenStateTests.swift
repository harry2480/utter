import Foundation
import Testing
import UtterCore
import UtterPersistence

/// ホーム画面の状態（#313）
@MainActor
struct HomeScreenStateTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
    return calendar
  }()

  /// 2026年11月3日〜12月2日の30日。`counts` は古い順の文字数（足りない日は 0）
  private func summary(counts: [Int] = [], streakDays: Int = 0) throws -> HomeUsageSummary {
    let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3)))
    let days = try (0..<HomeUsageSummary.dayCount).map { offset in
      let date = try #require(calendar.date(byAdding: .day, value: offset, to: start))
      return HomeUsageSummary.Day(
        date: try #require(UsageDate(date, in: calendar)),
        characterCount: offset < counts.count ? counts[offset] : 0)
    }
    return HomeUsageSummary(
      today: try #require(UsageDate(year: 2026, month: 12, day: 2)), days: days,
      streakDays: streakDays)
  }

  @Test("挨拶は名前を出さず「おかえりなさい」だけ")
  func greeting() {
    #expect(HomeScreenState.greeting == "おかえりなさい")
  }

  @Test("「統計を記録しない」ときは記録なしの状態になる（0 文字と区別する）")
  func notRecording() {
    #expect(HomeScreenState(status: .notRecording, calendar: calendar) == .notRecording)
  }

  @Test("今日の文字数・連続日数・合計を3桁ごとに区切って出す")
  func recordedTexts() throws {
    var counts = Array(repeating: 0, count: 30)
    counts[0] = 10_000
    counts[28] = 300
    counts[29] = 1_234
    let state = HomeScreenState(
      status: .recorded(try summary(counts: counts, streakDays: 2)), calendar: calendar)
    guard case .recorded(let overview) = state else {
      Issue.record("記録ありの状態にならない: \(state)")
      return
    }
    #expect(overview.todayText == "1,234 文字")
    #expect(overview.streakText == "2 日")
    #expect(overview.totalText == "11,534 文字")
    #expect(!overview.isEmpty)
  }

  @Test("グラフは30本で古い順に並び、最後が今日。各棒はその日の正午に置く")
  func bars() throws {
    let counts = Array(1...30)
    let overview = HomeUsageOverview(summary: try summary(counts: counts), calendar: calendar)
    #expect(overview.bars.count == 30)
    #expect(overview.bars.map(\.characterCount) == counts)
    #expect(overview.bars.first?.date == UsageDate(year: 2026, month: 11, day: 3))
    #expect(overview.bars.last?.date == UsageDate(year: 2026, month: 12, day: 2))
    let lastDay = try #require(overview.bars.last?.day)
    #expect(calendar.component(.hour, from: lastDay) == 12)
    #expect(UsageDate(lastDay, in: calendar) == UsageDate(year: 2026, month: 12, day: 2))
  }

  @Test("グラフの代替テキストは期間と合計を読む")
  func chartAccessibility() throws {
    let overview = HomeUsageOverview(
      summary: try summary(counts: [1_000, 2_000]), calendar: calendar)
    #expect(overview.periodText == "11月3日〜12月2日")
    #expect(overview.chartAccessibilityLabel == "過去30日の文字数の棒グラフ、11月3日〜12月2日")
    #expect(overview.chartAccessibilityValue == "合計 3,000 文字")
  }

  @Test("記録のない期間は 0 文字・0 日で、空として扱う")
  func emptyPeriod() throws {
    let overview = HomeUsageOverview(summary: try summary(), calendar: calendar)
    #expect(overview.todayText == "0 文字")
    #expect(overview.streakText == "0 日")
    #expect(overview.totalText == "0 文字")
    #expect(overview.isEmpty)
    #expect(overview.bars.count == 30)
  }

  @Test("読み込みの結果を状態にする。読めなければ失敗の状態")
  func modelReload() async throws {
    let recorded = try summary(counts: [5], streakDays: 0)
    let results = Results([.success(.recorded(recorded)), .failure(CancellationError())])
    let model = HomeScreenModel(calendar: calendar) { try results.next() }
    #expect(model.state == .loading)

    await model.reload()
    #expect(model.state == .recorded(HomeUsageOverview(summary: recorded, calendar: calendar)))

    await model.reload()
    #expect(model.state == .failed)
  }

  @Test("読み込みを重ねたとき、後から始めた読み込みの結果を出す（先の読み込みが遅れて終わっても上書きしない）")
  func laterReloadWins() async throws {
    let gate = Gate()
    let first = try summary(counts: [1])
    let calls = Results([.success(.recorded(first)), .success(.notRecording)])
    let model = HomeScreenModel(calendar: calendar) {
      let result = try calls.next()
      if case .recorded = result { await gate.wait() }
      return result
    }
    let slow = Task { await model.reload() }
    await gate.waitUntilWaiting()
    await model.reload()
    #expect(model.state == .notRecording)
    gate.open()
    await slow.value
    #expect(model.state == .notRecording)
  }

  @Test("記録しない設定に変えて読み直すと、記録なしの状態になる")
  func modelReloadAfterDisabling() async throws {
    let results = Results([.success(.recorded(try summary())), .success(.notRecording)])
    let model = HomeScreenModel(calendar: calendar) { try results.next() }
    await model.reload()
    await model.reload()
    #expect(model.state == .notRecording)
  }

  @Test("記録した文字数をデータベースから読み、記録しない設定ではデータベースを読まずに記録なしにする")
  func readsFromStore() async throws {
    let database = try UtterDatabase.inMemory()
    let store = UsageEventStore(database: database)
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9)))
    try store.record(
      UsageEvent(occurredAt: now, purpose: .dictation, outcome: .succeeded, characterCount: 42),
      calendar: calendar)

    let enabled = HomeScreenModel(calendar: calendar) {
      try store.homeUsageStatus(asOf: now, calendar: calendar, isRecordingEnabled: true)
    }
    await enabled.reload()
    guard case .recorded(let overview) = enabled.state else {
      Issue.record("記録ありの状態にならない: \(enabled.state)")
      return
    }
    #expect(overview.todayText == "42 文字")
    #expect(overview.streakText == "1 日")

    let disabled = HomeScreenModel(calendar: calendar) {
      try store.homeUsageStatus(asOf: now, calendar: calendar, isRecordingEnabled: false)
    }
    await disabled.reload()
    #expect(disabled.state == .notRecording)
  }
}

/// 読み込みのたびに順に返す結果
@MainActor
private final class Results {
  private var results: [Result<HomeUsageStatus, any Error>]

  init(_ results: [Result<HomeUsageStatus, any Error>]) {
    self.results = results
  }

  func next() throws -> HomeUsageStatus {
    try results.removeFirst().get()
  }
}

/// 1回目の読み込みを止めておく
@MainActor
private final class Gate {
  private var waiter: CheckedContinuation<Void, Never>?
  private var waitingObservers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    await withCheckedContinuation { continuation in
      waiter = continuation
      for observer in waitingObservers { observer.resume() }
      waitingObservers = []
    }
  }

  func waitUntilWaiting() async {
    if waiter != nil { return }
    await withCheckedContinuation { waitingObservers.append($0) }
  }

  func open() {
    waiter?.resume()
    waiter = nil
  }
}
