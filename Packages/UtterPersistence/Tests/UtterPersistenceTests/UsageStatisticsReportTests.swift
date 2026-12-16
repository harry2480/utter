import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 統計の画面の集計（AI-08, AC-22, #297）
struct UsageStatisticsReportTests {
  private let store: UsageEventStore
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }()

  init() throws {
    store = UsageEventStore(database: try UtterDatabase.inMemory())
  }

  private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
  }

  private func day(_ year: Int, _ month: Int, _ day: Int) -> UsageDate {
    UsageDate(year: year, month: month, day: day)!
  }

  private func cost(_ amount: Decimal, _ currency: String = "USD") -> UsageEvent.EstimatedCost {
    UsageEvent.EstimatedCost(
      amount: amount, currencyCode: currency, priceTableUpdatedOn: day(2026, 11, 1))
  }

  private func dictate(at date: Date, characters: Int = 10, seconds: Double = 3) throws {
    try store.record(
      UsageEvent(
        occurredAt: date, purpose: .dictation, outcome: .succeeded, recordingSeconds: seconds,
        characterCount: characters),
      calendar: calendar)
  }

  private func send(
    at date: Date, purpose: UsageEvent.Purpose = .refinement,
    destination: UsageEvent.Destination = .claude, model: String = "claude-haiku",
    tokens: Int? = 100, cost: UsageEvent.EstimatedCost? = nil,
    outcome: UsageEvent.Outcome = .succeeded
  ) throws {
    try store.record(
      UsageEvent(
        occurredAt: date, purpose: purpose, destination: destination, model: model,
        inputTokens: tokens, outputTokens: tokens.map { $0 / 2 }, estimatedCost: cost,
        outcome: outcome),
      calendar: calendar)
  }

  private func report(
    _ period: UsageStatisticsPeriod, now: Date
  ) throws -> UsageStatisticsReport {
    let status = try store.usageStatisticsStatus(
      period: period, asOf: now, calendar: calendar, isRecordingEnabled: true)
    guard case .recorded(let report) = status else {
      Issue.record("記録ありにならない")
      throw CancellationError()
    }
    return report
  }

  @Test("「記録しない」ときはデータベースを読まずに記録なしを返す")
  func notRecording() throws {
    try dictate(at: date(2026, 12, 1))
    let status = try store.usageStatisticsStatus(
      period: .thisMonth, asOf: date(2026, 12, 2), calendar: calendar, isRecordingEnabled: false)
    #expect(status == .notRecording)
  }

  @Test("今月は1日から今日までの日ごと。記録のない日も入れる")
  func thisMonthBuckets() throws {
    try send(at: date(2026, 12, 2), cost: cost(0.5))
    let report = try report(.thisMonth, now: date(2026, 12, 3))
    #expect(report.granularity == .day)
    #expect(
      report.buckets.map(\.key) == [
        .day(day(2026, 12, 1)), .day(day(2026, 12, 2)), .day(day(2026, 12, 3)),
      ])
    #expect(report.buckets.map(\.costs) == [[:], ["USD": 0.5], [:]])
  }

  @Test("先月は月の全日、直近12か月は今月を含む12か月の月ごと")
  func otherPeriods() throws {
    try send(at: date(2026, 2, 10), cost: cost(1))
    try send(at: date(2025, 12, 31), cost: cost(2))
    try send(at: date(2026, 3, 1), cost: cost(4))
    let lastMonth = try report(.lastMonth, now: date(2026, 3, 15))
    #expect(lastMonth.buckets.count == 28)
    #expect(lastMonth.costTotals == ["USD": 1])

    let year = try report(.last12Months, now: date(2026, 3, 15))
    #expect(year.granularity == .month)
    #expect(year.buckets.count == 12)
    #expect(year.buckets.first?.key == .month(try UsageMonth(year: 2025, month: 4)))
    #expect(year.buckets.last?.key == .month(try UsageMonth(year: 2026, month: 3)))
    #expect(year.costTotals == ["USD": 7])
  }

  @Test("回数・録音の合計時間・文字数・トークン数を数える")
  func counts() throws {
    try dictate(at: date(2026, 12, 1), characters: 10, seconds: 2)
    try dictate(at: date(2026, 12, 2), characters: 5, seconds: 1.5)
    try send(at: date(2026, 12, 2), tokens: 100, cost: cost(0.1))
    try send(
      at: date(2026, 12, 2), purpose: .cloudSpeechRecognition, destination: .openAIAPIKey,
      model: "gpt-transcribe", tokens: 40, cost: cost(0.2))
    let report = try report(.thisMonth, now: date(2026, 12, 2))
    #expect(report.dictationCount == 2)
    #expect(report.cloudSendCount == 2)
    #expect(report.recordingSeconds == 3.5)
    #expect(report.characterCount == 15)
    #expect(report.inputTokens == 140)
    #expect(report.outputTokens == 70)
    #expect(!report.isEmpty)
  }

  @Test("内訳は送信先・モデル・用途ごとに、件数の多い順")
  func breakdown() throws {
    try send(at: date(2026, 12, 1), destination: .openAIAPIKey, model: "gpt-mini", cost: cost(1))
    try send(at: date(2026, 12, 1), cost: cost(2))
    try send(at: date(2026, 12, 2), purpose: .edit, cost: cost(3))
    let report = try report(.thisMonth, now: date(2026, 12, 2))
    #expect(
      report.byDestination.map(\.key) == [.destination(.claude), .destination(.openAIAPIKey)])
    #expect(report.byDestination.first?.costs == ["USD": 5])
    #expect(report.byModel.map(\.key) == [.model("claude-haiku"), .model("gpt-mini")])
    #expect(report.byPurpose.map(\.key) == [.purpose(.refinement), .purpose(.edit)])
    #expect(report.byPurpose.first?.count == 2)
  }

  @Test("通貨が混ざるときは通貨ごとに分け、足し合わせない")
  func currencies() throws {
    try send(at: date(2026, 12, 1), cost: cost(1, "USD"))
    try send(at: date(2026, 12, 1), cost: cost(150, "JPY"))
    let report = try report(.thisMonth, now: date(2026, 12, 1))
    #expect(report.costTotals == ["USD": 1, "JPY": 150])
    #expect(report.hasMultipleCurrencies)
    #expect(report.currencies == ["JPY", "USD"])
    #expect(report.buckets.first?.costs == ["USD": 1, "JPY": 150])
  }

  @Test("単価表がなく費用を出せない送信は 0 にせず、件数と区切りで分かる。Sign in with ChatGPT は対象外として別に数える")
  func unpricedAndNotApplicable() throws {
    try send(at: date(2026, 12, 1), cost: nil)
    try send(at: date(2026, 12, 2), destination: .chatGPTSignIn, model: "gpt", cost: nil)
    // 予算超過などで送らなかった（トークン数がない）ものは単価表がないことにしない
    try send(at: date(2026, 12, 2), tokens: nil, cost: nil, outcome: .failed(.budgetExceeded))
    let report = try report(.thisMonth, now: date(2026, 12, 2))
    #expect(report.unpricedCount == 1)
    #expect(report.notApplicableCount == 1)
    #expect(report.costTotals.isEmpty)
    #expect(report.buckets[0].isUnpriced)
    #expect(!report.buckets[1].isUnpriced)
    let claude = try #require(report.byDestination.first { $0.key == .destination(.claude) })
    #expect(claude.unpricedCount == 1)
    let chatGPT = try #require(
      report.byDestination.first { $0.key == .destination(.chatGPTSignIn) })
    #expect(chatGPT.notApplicableCount == 1)
  }

  @Test("1つの日に単価表のある送信とない送信が混ざると、一部だけ出せなかった日として分かる")
  func partiallyUnpriced() throws {
    try send(at: date(2026, 12, 1), cost: cost(1))
    try send(at: date(2026, 12, 1), cost: nil)
    let report = try report(.thisMonth, now: date(2026, 12, 1))
    #expect(report.buckets[0].isPartiallyUnpriced)
    #expect(!report.buckets[0].isUnpriced)
    #expect(report.costTotals == ["USD": 1])
  }

  @Test("同じ件数の内訳は最初に現れた順に並ぶ")
  func breakdownTies() throws {
    try send(at: date(2026, 12, 1, hour: 9), model: "b", cost: cost(1))
    try send(at: date(2026, 12, 1, hour: 10), model: "a", cost: cost(1))
    let report = try report(.thisMonth, now: date(2026, 12, 1))
    #expect(report.byModel.map(\.key) == [.model("b"), .model("a")])
  }

  @Test("今日より後の記録と、期間より前の月の記録は数えない")
  func excludesOutOfRange() throws {
    try send(at: date(2026, 12, 3), cost: cost(1))
    try send(at: date(2025, 12, 31), cost: cost(2))
    try send(at: date(2026, 12, 2), cost: cost(4))
    #expect(try report(.thisMonth, now: date(2026, 12, 2)).costTotals == ["USD": 4])
    // 直近 12 か月は 2026 年 1 月から
    #expect(try report(.last12Months, now: date(2026, 12, 2)).costTotals == ["USD": 4])
  }

  @Test("失敗と退避は種類ごとに、取消は別に数える")
  func failures() throws {
    try send(at: date(2026, 12, 1), outcome: .failed(.timeout))
    try send(at: date(2026, 12, 1), outcome: .failed(.timeout))
    try send(at: date(2026, 12, 1), outcome: .failed(.quotaExceeded))
    try send(at: date(2026, 12, 1), outcome: .fellBack(.validationFailed))
    try send(at: date(2026, 12, 1), outcome: .fellBack(nil))
    try send(at: date(2026, 12, 1), outcome: .cancelled)
    let report = try report(.thisMonth, now: date(2026, 12, 1))
    #expect(
      report.failures == [
        .init(failure: .timeout, count: 2), .init(failure: .quotaExceeded, count: 1),
      ])
    #expect(report.fallbacks.count == 2)
    #expect(report.fallbacks.contains(.init(failure: nil, count: 1)))
    #expect(report.cancelledCount == 1)
  }

  @Test("単価表の更新日を新しい順に持つ")
  func priceTableDates() throws {
    try send(at: date(2026, 12, 1), cost: cost(1))
    try send(
      at: date(2026, 12, 1),
      cost: UsageEvent.EstimatedCost(
        amount: 1, currencyCode: "USD", priceTableUpdatedOn: day(2026, 11, 20)))
    let report = try report(.thisMonth, now: date(2026, 12, 1))
    #expect(report.priceTableDates == [day(2026, 11, 20), day(2026, 11, 1)])
  }

  @Test("記録のない期間は空で、すべての区切りが費用なし")
  func emptyPeriod() throws {
    let report = try report(.lastMonth, now: date(2026, 12, 1))
    #expect(report.isEmpty)
    #expect(report.buckets.count == 30)
    #expect(report.buckets.allSatisfy { $0.costs.isEmpty && !$0.isUnpriced })
    #expect(report.costTotals.isEmpty)
  }

  @Test("月の加減算は年をまたぎ、うるう年の2月は29日")
  func monthArithmetic() throws {
    let january = try UsageMonth(year: 2026, month: 1)
    #expect(try january.adding(months: -1) == UsageMonth(year: 2025, month: 12))
    #expect(try january.adding(months: 13) == UsageMonth(year: 2027, month: 2))
    #expect(try UsageMonth(year: 2028, month: 2).dayCount == 29)
    #expect(try UsageMonth(year: 2100, month: 2).dayCount == 28)
  }
}

/// 統計の画面の名前と書式（#297）
struct UsageStatisticsTextTests {
  @Test("金額は通貨ごとに分けて並べ、足し合わせない。空なら出さない")
  func costs() {
    #expect(UsageStatisticsText.costs([:]) == nil)
    let text = UsageStatisticsText.costs(["USD": 1.5, "JPY": 150])
    #expect(text?.contains(" / ") == true)
    #expect(text?.hasPrefix(UsageStatisticsText.currency("JPY", 150)) == true)
  }

  @Test("最小の桁に満たない額は 0 と見せない")
  func smallAmounts() {
    #expect(
      UsageStatisticsText.currency("USD", 0.0004) == "<" + UsageStatisticsText.currency("USD", 0.01)
    )
    #expect(UsageStatisticsText.currency("USD", 0) == UsageStatisticsText.currency("USD", 0.0))
    // 円は1円が最小の桁で、その半分に満たない額だけ「<」にする
    #expect(!UsageStatisticsText.currency("JPY", 0.6).hasPrefix("<"))
    #expect(UsageStatisticsText.currency("JPY", 0.2).hasPrefix("<"))
  }

  @Test("時間は時・分・秒で出す")
  func duration() {
    #expect(UsageStatisticsText.duration(5.9) == "5秒")
    #expect(UsageStatisticsText.duration(184) == "3分4秒")
    #expect(UsageStatisticsText.duration(3_720) == "1時間2分")
    #expect(UsageStatisticsText.duration(.nan) == "0秒")
  }

  @Test("数は3桁ごとに区切る")
  func number() {
    #expect(UsageStatisticsText.number(12_345) == "12,345")
  }

  @Test("期間・用途・送信先・失敗の種類の名前")
  func names() {
    #expect(UsageStatisticsPeriod.allCases.map(\.displayName) == ["今月", "先月", "直近12か月"])
    #expect(UsageEvent.Destination.chatGPTSignIn.displayName == "Sign in with ChatGPT")
    #expect(UsageEvent.Purpose.translation.displayName == "翻訳")
    #expect(UsageEvent.Purpose.ask.displayName == "質問")
    #expect(UsageEvent.Purpose.translationFollowUp.displayName == "翻訳の質問")
    #expect(
      Set(UsageEvent.Purpose.allCases.map(\.displayName)).count == UsageEvent.Purpose.allCases.count
    )
    #expect(UsageEvent.Failure.allCases.allSatisfy { !$0.displayName.isEmpty })
    #expect(UsageStatisticsReport.FailureCount(failure: nil, count: 1).displayName == "理由不明")
  }
}

/// 統計の画面の状態（#297）
@MainActor
struct UsageStatisticsModelTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }()

  private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
  }

  private func spend(_ store: UsageEventStore, _ amount: Decimal, _ currency: String, at date: Date)
    throws
  {
    try store.record(
      UsageEvent(
        occurredAt: date, purpose: .refinement, destination: .claude, model: "m",
        inputTokens: 1, outputTokens: 1,
        estimatedCost: UsageEvent.EstimatedCost(
          amount: amount, currencyCode: currency,
          priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!),
        outcome: .succeeded),
      calendar: calendar)
  }

  @Test("先月を選んでも、予算の進みには今月の内訳（予算の通貨の分だけ）と今日の日を使う")
  func thisMonthBreakdown() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    try spend(store, 40, "JPY", at: date(2026, 12, 2))
    try spend(store, 1, "USD", at: date(2026, 12, 2))
    try spend(store, 500, "JPY", at: date(2026, 11, 2))
    let now = date(2026, 12, 5)
    let model = UsageStatisticsModel { [calendar] period in
      try store.usageStatisticsStatus(
        period: period, asOf: now, calendar: calendar, isRecordingEnabled: true)
    }
    model.period = .lastMonth
    await model.reload()
    let breakdown = try #require(
      model.thisMonthBreakdown(currencyCode: "JPY", month: 12))
    #expect(breakdown.total == 40)
    #expect(breakdown.dayOfMonth == 5)
    #expect(breakdown.daysInMonth == 31)
    #expect(model.thisMonthBreakdown(currencyCode: "JPY", month: 11) == nil)
  }

  @Test("記録しない・読めないときは今月の内訳を持たない")
  func noBreakdownWithoutRecords() async {
    let notRecording = UsageStatisticsModel { _ in .notRecording }
    await notRecording.reload()
    #expect(notRecording.state == .notRecording)
    #expect(notRecording.thisMonthBreakdown(currencyCode: "JPY", month: 12) == nil)

    let failing = UsageStatisticsModel { _ in throw CancellationError() }
    await failing.reload()
    #expect(failing.state == .failed)
  }

  @Test("先月を読んだ後、今月を読む前に記録をオフにしたら、記録しない状態を出す")
  func turnedOffWhileLoading() async throws {
    let store = UsageEventStore(database: try UtterDatabase.inMemory())
    try spend(store, 500, "JPY", at: date(2026, 11, 2))
    let now = date(2026, 12, 5)
    let model = UsageStatisticsModel { [calendar] period in
      try store.usageStatisticsStatus(
        period: period, asOf: now, calendar: calendar,
        isRecordingEnabled: period == .lastMonth)
    }
    model.period = .lastMonth
    await model.reload()
    #expect(model.state == .notRecording)
    #expect(model.thisMonthBreakdown(currencyCode: "JPY", month: 12) == nil)
  }
}
