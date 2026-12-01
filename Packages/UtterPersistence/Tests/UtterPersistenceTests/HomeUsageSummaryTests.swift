import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 暦と日時を固定するための補助。
/// 集計の日付の計算はグレゴリオ暦が前提（保存する日 `UsageDate` が元号を持たないため。#296 の保存形式）なので、グレゴリオ暦だけで確かめる
private enum HomeUsageClock {
  static func calendar(_ identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier)!
    return calendar
  }

  static let tokyo = calendar("Asia/Tokyo")
  static let losAngeles = calendar("America/Los_Angeles")
  /// 夏時間の始まりの日に 0 時がない（0 時が 1 時に飛ぶ）
  static let havana = calendar("America/Havana")

  static func date(
    _ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0, second: Int = 0,
    in calendar: Calendar = tokyo
  ) -> Date {
    calendar.date(
      from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
  }
}

struct HomeUsageSummaryTests {
  private let database: UtterDatabase
  private let store: UsageEventStore

  init() throws {
    database = try UtterDatabase.inMemory()
    store = UsageEventStore(database: database)
  }

  /// 東京の暦で、`first` の日から `count` 日続けて毎日 `characters` 文字を記録する
  private func dictateDaily(_ characters: Int, from first: Date, count: Int) throws {
    for offset in 0..<count {
      try dictate(
        characters, at: HomeUsageClock.tokyo.date(byAdding: .day, value: offset, to: first)!)
    }
  }

  private func day(_ year: Int, _ month: Int, _ day: Int) -> UsageDate {
    UsageDate(year: year, month: month, day: day)!
  }

  /// 挿入まで終えた音声入力の1回を記録する
  private func dictate(
    _ characters: Int, at date: Date, calendar: Calendar = HomeUsageClock.tokyo
  ) throws {
    try store.record(
      UsageEvent(
        occurredAt: date, purpose: .dictation, outcome: .succeeded, recordingSeconds: 3,
        characterCount: characters),
      calendar: calendar)
  }

  /// 東京の暦で、`year`-`month`-`day` の正午に音声入力を記録する
  private func dictate(_ characters: Int, on year: Int, _ month: Int, _ day: Int) throws {
    try dictate(characters, at: HomeUsageClock.date(year, month, day))
  }

  private func summarize(
    at now: Date, calendar: Calendar = HomeUsageClock.tokyo
  ) throws -> HomeUsageSummary {
    let status = try store.homeUsageStatus(
      asOf: now, calendar: calendar, isRecordingEnabled: true)
    guard case .recorded(let summary) = status else {
      Issue.record("記録している状態を返していない")
      throw CancellationError()
    }
    return summary
  }

  // MARK: - 記録しない設定

  @Test("AI-08: 統計を記録しない設定では、記録が残っていても 0 と区別できる状態を返す")
  func reportsNotRecording() throws {
    try dictate(120, on: 2026, 12, 1)

    let disabled = try store.homeUsageStatus(
      asOf: HomeUsageClock.date(2026, 12, 1, hour: 18), calendar: HomeUsageClock.tokyo,
      isRecordingEnabled: false)
    #expect(disabled == .notRecording)

    // 記録していて記録がないときは、`notRecording` ではなく 0 の集計を返す
    let emptyStore = UsageEventStore(database: try UtterDatabase.inMemory())
    let empty = try emptyStore.homeUsageStatus(
      asOf: HomeUsageClock.date(2026, 12, 1), calendar: HomeUsageClock.tokyo,
      isRecordingEnabled: true)
    guard case .recorded(let zero) = empty else {
      Issue.record("記録がないときも集計を返す")
      return
    }
    #expect(zero.todayCharacterCount == 0)
    #expect(zero.totalCharacterCount == 0)
    #expect(zero.streakDays == 0)
    #expect(zero.days.count == HomeUsageSummary.dayCount)
  }

  // MARK: - 30 日の推移

  @Test("AI-08: 30 日の推移は古い順で今日で終わり、記録のない日を 0 で埋め、音声入力の文字数だけを日ごとに足す")
  func fillsThirtyDays() throws {
    try dictate(10, on: 2026, 12, 10)
    try dictate(15, on: 2026, 12, 10)
    try dictate(7, on: 2026, 12, 12)
    // 音声入力ではない記録（整形の送信）は文字数を持っていても数えない
    try store.record(
      UsageEvent(
        occurredAt: HomeUsageClock.date(2026, 12, 12), purpose: .refinement,
        destination: .claude, model: "claude-haiku-5-5", outcome: .succeeded,
        characterCount: 999),
      calendar: HomeUsageClock.tokyo)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12, hour: 20))

    #expect(summary.today == day(2026, 12, 12))
    #expect(summary.days.count == 30)
    #expect(summary.days.first?.date == day(2026, 11, 13))
    #expect(summary.days.last?.date == day(2026, 12, 12))
    #expect(summary.todayCharacterCount == 7)
    #expect(summary.totalCharacterCount == 32)
    let counts = Dictionary(uniqueKeysWithValues: summary.days.map { ($0.date, $0.characterCount) })
    #expect(counts[day(2026, 12, 10)] == 25)
    #expect(counts[day(2026, 12, 11)] == 0)
    #expect(summary.days.filter { $0.characterCount == 0 }.count == 28)
    // 日付は1日ずつ並び、重ならない
    #expect(Set(summary.days.map(\.date)).count == 30)
  }

  @Test("AI-08: 30 日の範囲は今日を含めて 29 日前までで、30 日前は推移と合計に入れない")
  func boundsThirtyDayWindow() throws {
    try dictate(5, on: 2026, 11, 12)  // 30 日前
    try dictate(8, on: 2026, 11, 13)  // 29 日前（範囲の最初）

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12))

    #expect(summary.days.first == HomeUsageSummary.Day(date: day(2026, 11, 13), characterCount: 8))
    #expect(summary.totalCharacterCount == 8)
    #expect(!summary.days.contains { $0.date == day(2026, 11, 12) })
  }

  @Test("AI-08: 月またぎ・年またぎでも日が続き、前の月の記録も数える")
  func crossesMonthAndYear() throws {
    try dictate(3, on: 2026, 12, 5)  // 範囲の最初
    try dictate(4, on: 2026, 12, 31)
    try dictate(6, on: 2027, 1, 1)
    try dictate(9, on: 2027, 1, 3)

    let summary = try summarize(at: HomeUsageClock.date(2027, 1, 3))

    #expect(summary.days.first?.date == day(2026, 12, 5))
    let dates = summary.days.map(\.date)
    let newYear = try #require(dates.firstIndex(of: day(2027, 1, 1)))
    #expect(dates[newYear - 1] == day(2026, 12, 31))
    #expect(summary.totalCharacterCount == 22)
    #expect(summary.todayCharacterCount == 9)
  }

  // MARK: - 日の区切り

  @Test("AI-08: 深夜 0 時で日を区切る（23時59分59秒は前の日、0時0分0秒は次の日）")
  func splitsDaysAtMidnight() throws {
    try dictate(11, at: HomeUsageClock.date(2026, 12, 1, hour: 23, minute: 59, second: 59))
    try dictate(22, at: HomeUsageClock.date(2026, 12, 2, hour: 0))

    let beforeMidnight = try summarize(
      at: HomeUsageClock.date(2026, 12, 1, hour: 23, minute: 59, second: 59))
    #expect(beforeMidnight.today == day(2026, 12, 1))
    #expect(beforeMidnight.todayCharacterCount == 11)
    // 次の日の記録（まだ来ていない日）は推移にも合計にも入れない
    #expect(beforeMidnight.totalCharacterCount == 11)

    let afterMidnight = try summarize(at: HomeUsageClock.date(2026, 12, 2, hour: 0, second: 1))
    #expect(afterMidnight.today == day(2026, 12, 2))
    #expect(afterMidnight.todayCharacterCount == 22)
    #expect(afterMidnight.days.dropLast().last?.characterCount == 11)
    #expect(afterMidnight.streakDays == 2)
  }

  @Test("AI-08: 日は記録した時点の暦で区切った日で数え、今日は集計する時点の暦で決める")
  func usesCalendarTimeZone() throws {
    // ロサンゼルスの 12月1日 10時 = 東京の 12月2日 3時
    let instant = HomeUsageClock.date(2026, 12, 1, hour: 10, in: HomeUsageClock.losAngeles)
    try dictate(40, at: instant, calendar: HomeUsageClock.losAngeles)

    let inLosAngeles = try summarize(at: instant, calendar: HomeUsageClock.losAngeles)
    #expect(inLosAngeles.today == day(2026, 12, 1))
    #expect(inLosAngeles.todayCharacterCount == 40)
    #expect(inLosAngeles.streakDays == 1)

    // 同じ時刻でも東京の暦では今日が 12月2日で、記録はロサンゼルスで区切った 12月1日（昨日）のまま
    let inTokyo = try summarize(at: instant, calendar: HomeUsageClock.tokyo)
    #expect(inTokyo.today == day(2026, 12, 2))
    #expect(inTokyo.todayCharacterCount == 0)
    #expect(
      inTokyo.days.dropLast().last
        == HomeUsageSummary.Day(date: day(2026, 12, 1), characterCount: 40))
    #expect(inTokyo.streakDays == 1)
  }

  @Test("AI-08: 夏時間の切り替えをまたいでも日が1日ずつ並ぶ")
  func crossesDaylightSavingTime() throws {
    // ロサンゼルスでは 2026年11月1日に夏時間が終わる（その日は 25 時間）
    let losAngeles = HomeUsageClock.losAngeles
    for dayNumber in [31, 32, 33] {
      try dictate(
        1, at: HomeUsageClock.date(2026, 10, dayNumber, hour: 1, in: losAngeles),
        calendar: losAngeles)
    }
    let summary = try summarize(
      at: HomeUsageClock.date(2026, 11, 2, hour: 23, in: losAngeles), calendar: losAngeles)

    #expect(
      Array(summary.days.suffix(3).map(\.date)) == [
        day(2026, 10, 31), day(2026, 11, 1), day(2026, 11, 2),
      ])
    #expect(summary.streakDays == 3)
    #expect(Set(summary.days.map(\.date)).count == 30)
  }

  // MARK: - 連続日数

  @Test("AI-08: 今日がまだ 0 なら昨日から遡って数える")
  func keepsStreakWhenTodayIsEmpty() throws {
    try dictate(5, on: 2026, 12, 9)
    try dictate(5, on: 2026, 12, 10)
    try dictate(5, on: 2026, 12, 11)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12, hour: 8))

    #expect(summary.todayCharacterCount == 0)
    #expect(summary.streakDays == 3)
  }

  @Test("AI-08: 今日に記録があれば今日を含めて数え、途中で途切れたらそこで止める")
  func stopsStreakAtGap() throws {
    try dictate(5, on: 2026, 12, 8)
    try dictate(5, on: 2026, 12, 9)
    // 12月10日は記録なし
    try dictate(5, on: 2026, 12, 11)
    try dictate(5, on: 2026, 12, 12)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12, hour: 20))

    #expect(summary.streakDays == 2)
  }

  @Test("AI-08: 今日も昨日も 0 なら、それより前に記録があっても連続日数は 0")
  func resetsStreakAfterMissedDay() throws {
    try dictate(5, on: 2026, 12, 9)
    try dictate(5, on: 2026, 12, 10)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12))

    #expect(summary.streakDays == 0)
    #expect(summary.totalCharacterCount == 10)
  }

  @Test("AI-08: 文字数が 0 の音声入力だけの日は続いた日に数えない")
  func ignoresZeroCharacterDays() throws {
    try dictate(5, on: 2026, 12, 10)
    try dictate(0, on: 2026, 12, 11)
    try dictate(5, on: 2026, 12, 12)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12))

    #expect(summary.streakDays == 1)
  }

  @Test("AI-08: 30 日を超えて続く連続日数は、月をまたいで遡って数える（推移と合計は 30 日のまま）")
  func countsStreakBeyondThirtyDays() throws {
    // 2026年10月1日から12月12日までの 73 日、毎日 2 文字
    let start = HomeUsageClock.date(2026, 10, 1)
    for offset in 0..<73 {
      let date = HomeUsageClock.tokyo.date(byAdding: .day, value: offset, to: start)!
      try dictate(2, at: date)
    }
    // 途切れた日より前の記録は数えない
    try dictate(2, on: 2026, 9, 29)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12, hour: 21))

    #expect(summary.streakDays == 73)
    #expect(summary.days.count == 30)
    #expect(summary.totalCharacterCount == 60)
  }

  // MARK: - レビューの指摘で足した境界

  @Test("AI-08: 記録しない設定ではデータベースを読まない（読めない記録があっても失敗しない）")
  func skipsDatabaseWhenNotRecording() throws {
    try dictate(10, on: 2026, 12, 1)
    // 読むと corruptedRecord になる行を入れる
    try database.writer.write { db in
      try db.execute(
        sql: """
          INSERT INTO usageEvent (occurredAt, monthIndex, dayIndex, purpose, outcome)
          VALUES (?, ?, ?, 'unknownPurpose', 'succeeded')
          """,
        arguments: [
          HomeUsageClock.date(2026, 12, 1).timeIntervalSince1970,
          try UsageMonth(year: 2026, month: 12).index, 20_261_201,
        ])
    }
    let now = HomeUsageClock.date(2026, 12, 1, hour: 18)

    // 記録する設定なら読んで失敗する（読んだことが分かる）
    #expect(throws: UsageEventStoreError.corruptedRecord) {
      try store.homeUsageStatus(asOf: now, calendar: HomeUsageClock.tokyo, isRecordingEnabled: true)
    }
    let skipped = try store.homeUsageStatus(
      asOf: now, calendar: HomeUsageClock.tokyo, isRecordingEnabled: false)
    #expect(skipped == .notRecording)
  }

  @Test("AI-08: 30 日の合計が桁あふれしたら上限で止める")
  func capsTotalOnOverflow() throws {
    try dictate(Int.max, on: 2026, 12, 10)
    try dictate(Int.max, on: 2026, 12, 11)
    try dictate(1, on: 2026, 12, 12)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 12, hour: 20))

    #expect(summary.totalCharacterCount == Int.max)
    #expect(summary.todayCharacterCount == 1)
    #expect(summary.streakDays == 3)
  }

  @Test("AI-08: 0 時がない日（ハバナの夏時間の始まり）をまたいでも日がずれない")
  func handlesMissingMidnight() throws {
    // ハバナでは 2026年3月8日 0 時が 1 時に飛ぶ
    let havana = HomeUsageClock.havana
    for dayNumber in [7, 8, 9] {
      try dictate(
        1, at: HomeUsageClock.date(2026, 3, dayNumber, hour: 12, in: havana), calendar: havana)
    }
    let summary = try summarize(
      at: HomeUsageClock.date(2026, 3, 9, hour: 9, in: havana), calendar: havana)

    #expect(
      Array(summary.days.suffix(3).map(\.date)) == [
        day(2026, 3, 7), day(2026, 3, 8), day(2026, 3, 9),
      ])
    #expect(summary.days.first?.date == day(2026, 2, 8))
    #expect(Set(summary.days.map(\.date)).count == 30)
    #expect(summary.streakDays == 3)
  }

  @Test("AI-08: 連続日数が年をまたぐときは、前の年の月を読み足して数える")
  func readsPreviousYearForStreak() throws {
    // 2026年12月10日から2027年1月31日までの 53 日。30 日の範囲（1月2日から）は1月だけを読む
    try dictateDaily(4, from: HomeUsageClock.date(2026, 12, 10), count: 53)

    let summary = try summarize(at: HomeUsageClock.date(2027, 1, 31, hour: 20))

    #expect(summary.days.first?.date == day(2027, 1, 2))
    #expect(summary.streakDays == 53)
    #expect(summary.totalCharacterCount == 120)
  }

  @Test("AI-08: 今日が 0 で、昨日が前の月にあり、さらに前の月まで続くときも数える")
  func countsStreakFromPreviousMonthWhenTodayIsEmpty() throws {
    // 2026年10月25日から11月30日までの 37 日。今日は12月1日で、まだ記録がない
    try dictateDaily(2, from: HomeUsageClock.date(2026, 10, 25), count: 37)

    let summary = try summarize(at: HomeUsageClock.date(2026, 12, 1, hour: 8))

    #expect(summary.todayCharacterCount == 0)
    #expect(summary.days.first?.date == day(2026, 11, 2))
    #expect(summary.streakDays == 37)
  }
}
