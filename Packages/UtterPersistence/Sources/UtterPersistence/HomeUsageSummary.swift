import Foundation
import UtterCore

/// ホームに出す音声入力の文字数の集計（AI-08, WIN-04, #312）。画面から切り離した値で、数と日付だけを持ち、本文は持たない。
///
/// 数えるのは `usageEvent` 表の音声入力（`UsageEvent.Purpose.dictation`）の文字数（`characterCount`）だけ。
/// 音声入力は入力先へ挿入（iOS は保存）まで終えた回だけが記録されている（#296）。
/// 日は記録した時点の端末の暦とタイムゾーンで区切って保存した日（`UsageEventRecord.day`）で数え、
/// 「今日」は集計する時点の暦と現在時刻で決める。
public struct HomeUsageSummary: Hashable, Sendable {
  /// 推移に並べる日数（今日を含む）
  public static let dayCount = 30

  /// 連続日数を遡る上限。記録は 13 か月で消える（`UsageEventStore.retainedMonths`）ため、それに見合う日数で止める
  public static let maxStreakDays = UsageEventStore.retainedMonths * 31

  /// 1日の文字数
  public struct Day: Hashable, Sendable {
    public let date: UsageDate
    public let characterCount: Int

    public init(date: UsageDate, characterCount: Int) {
      self.date = date
      self.characterCount = characterCount
    }
  }

  /// 今日
  public let today: UsageDate
  /// 過去 30 日（今日を含む）の日別の文字数。古い順で、最後が今日。記録のない日は 0
  public let days: [Day]
  /// 連続日数。今日（今日がまだ 0 なら昨日）から遡って、文字数が 1 以上の日が続く日数。30 日を超えても数える
  public let streakDays: Int

  public init(today: UsageDate, days: [Day], streakDays: Int) {
    self.today = today
    self.days = days
    self.streakDays = streakDays
  }

  /// 今日の文字数
  public var todayCharacterCount: Int {
    days.last(where: { $0.date == today })?.characterCount ?? 0
  }

  /// 30 日の合計。桁あふれしたら上限で止める
  public var totalCharacterCount: Int {
    days.reduce(0) { Self.sum($0, $1.characterCount) }
  }

  static func sum(_ total: Int, _ value: Int) -> Int {
    let (result, overflow) = total.addingReportingOverflow(value)
    return overflow ? .max : result
  }
}

/// ホームの集計の状態。「統計を記録しない」設定のときは、0 と区別して `notRecording` を返す
public enum HomeUsageStatus: Hashable, Sendable {
  /// 「統計を記録する」（`AppSettings.usageStatisticsEnabled`）がオフ
  case notRecording
  case recorded(HomeUsageSummary)
}

extension UsageEventStore {
  /// ホームに出す集計を `usageEvent` 表から求める。新しい表は使わない。
  ///
  /// - Parameters:
  ///   - now: 現在時刻
  ///   - calendar: 「今日」と日の並びを決める暦。記録の口（`UsageEventRecorder`）に渡したのと同じ `Calendar` の値を渡す。
  ///     毎回 `.current` を作り直さない（記録と集計で暦・タイムゾーンが違うと、今日の記録を今日として数えられないことがある）。
  ///     日付の計算はグレゴリオ暦を前提にする（保存する日 `UsageDate` が元号を持たないため。#296 の保存形式）
  ///   - isRecordingEnabled: 最新の「統計を記録する」の設定。オフならデータベースを読まずに `notRecording` を返す
  public func homeUsageStatus(
    asOf now: Date, calendar: Calendar, isRecordingEnabled: Bool
  ) throws -> HomeUsageStatus {
    guard isRecordingEnabled else { return .notRecording }
    guard let today = UsageDate(now, in: calendar) else { throw UsageEventStoreError.invalidDate }
    let dates = try (0..<HomeUsageSummary.dayCount).reversed().map {
      try Self.date(today, addingDays: -$0, calendar: calendar)
    }
    var oldestRead = try Self.month(of: dates[0])
    var counts = try dictationCharacterCounts(from: oldestRead, through: Self.month(of: today))
    let days = dates.map { HomeUsageSummary.Day(date: $0, characterCount: counts[$0] ?? 0) }

    // 連続日数。読んだ範囲より前へ続くときは、1か月ずつ遡って読み足す
    var day =
      (counts[today] ?? 0) > 0 ? today : try Self.date(today, addingDays: -1, calendar: calendar)
    var streak = 0
    while streak < HomeUsageSummary.maxStreakDays {
      let month = try Self.month(of: day)
      if month < oldestRead {
        oldestRead = month
        counts.merge(try dictationCharacterCounts(from: month, through: month)) {
          HomeUsageSummary.sum($0, $1)
        }
      }
      guard (counts[day] ?? 0) > 0 else { break }
      streak += 1
      // 必ず前の日へ進む（暦の計算が進まなければ止める）
      guard let previous = try? Self.date(day, addingDays: -1, calendar: calendar), previous < day
      else { break }
      day = previous
    }
    return .recorded(HomeUsageSummary(today: today, days: days, streakDays: streak))
  }

  /// 期間の音声入力の文字数を、記録した日ごとに合計する（期間と区分での集計 `UsageEventTotal.totals` を使う）
  private func dictationCharacterCounts(
    from start: UsageMonth, through end: UsageMonth
  ) throws -> [UsageDate: Int] {
    let dictations = try records(from: start, through: end).filter {
      $0.event.purpose == .dictation
    }
    var counts: [UsageDate: Int] = [:]
    for total in UsageEventTotal.totals(of: dictations, by: .day) {
      if case .day(let date) = total.key {
        counts[date] = total.characterCount
      }
    }
    return counts
  }

  /// `date` から `days` 日ずらした日。暦の日付で数え、時刻とタイムゾーンの切り替え（夏時間）に左右されない
  private static func date(
    _ date: UsageDate, addingDays days: Int, calendar: Calendar
  ) throws -> UsageDate {
    // 正午で数え、0時がない日（夏時間の切り替え）でも日付を外さない。日の桁のあふれは暦が月・年へ繰り上げる
    let components = DateComponents(
      year: date.year, month: date.month, day: date.day + days, hour: 12)
    guard let moved = calendar.date(from: components), let result = UsageDate(moved, in: calendar)
    else { throw UsageEventStoreError.invalidDate }
    return result
  }

  private static func month(of date: UsageDate) throws -> UsageMonth {
    guard let month = try? UsageMonth(year: date.year, month: date.month) else {
      throw UsageEventStoreError.invalidDate
    }
    return month
  }
}
