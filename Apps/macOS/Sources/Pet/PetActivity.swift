import Foundation
import UtterCore
import UtterPersistence

/// ペット画面の「活動記録」の値（PET-11）。日ごとの文字数と回数だけから作る
struct PetActivity: Equatable, Sendable {
  struct Day: Equatable, Sendable, Identifiable {
    let day: UsageDate
    /// グラフの横軸に使う、その日の 0 時
    let date: Date
    var characterCount = 0
    var inputCount = 0

    var id: Int { day.index }
  }

  enum Period: Int, CaseIterable, Identifiable {
    case week = 7
    case month = 30
    case quarter = 90

    var id: Int { rawValue }
    var title: String { "\(rawValue)日間" }
  }

  struct Total: Equatable {
    var characterCount = 0
    var inputCount = 0
    /// 音声入力をした日の数
    var dayCount = 0

    init(_ days: some Sequence<Day>) {
      for day in days where day.inputCount > 0 {
        characterCount += day.characterCount
        inputCount += day.inputCount
        dayCount += 1
      }
    }
  }

  /// 読む日数。いちばん長い期間と、その前の同じ長さの期間
  static let dayCount = Period.quarter.rawValue * 2
  /// 濃淡の表の週の数。今週を含む
  static let weekCount = 13

  /// 古い順。最後が今日で、音声入力のない日も入る
  let days: [Day]
  /// 週ごとの日。古い週が先で、月曜から並ぶ
  let weeks: [[Day]]

  /// - Parameter records: 音声入力のあった日の量
  init(records: [PetDay], today: UsageDate) {
    let counts = Dictionary(records.map { ($0.dayIndex, $0) }) { _, new in new }
    let calendar = Calendar(identifier: .gregorian)
    let end = calendar.date(
      from: DateComponents(year: today.year, month: today.month, day: today.day))
    let days = (0..<Self.dayCount).reversed().compactMap { offset -> Day? in
      guard let end, let date = calendar.date(byAdding: .day, value: -offset, to: end),
        let day = UsageDate(date, in: calendar)
      else { return nil }
      let record = counts[day.index]
      return Day(
        day: day, date: date, characterCount: record?.characterCount ?? 0,
        inputCount: record?.inputCount ?? 0)
    }
    self.days = days
    // 日曜が 1、月曜が 2
    let weekday = days.last.map { (calendar.component(.weekday, from: $0.date) + 5) % 7 } ?? 0
    let shown = Array(days.suffix((Self.weekCount - 1) * 7 + weekday + 1))
    weeks = stride(from: 0, to: shown.count, by: 7).map {
      Array(shown[$0..<min($0 + 7, shown.count)])
    }
  }

  /// 今日までの `period` の日。古い順
  func days(in period: Period) -> ArraySlice<Day> { days.suffix(period.rawValue) }

  /// 前の同じ長さの期間と比べた文字数の増減（%）。小数は切り捨てるので、900 以上なら必ず 10 倍以上。
  /// 前の期間に音声入力がなければ `nil`
  func change(in period: Period) -> Int? {
    let previous = Total(days.dropLast(period.rawValue).suffix(period.rawValue)).characterCount
    guard previous > 0 else { return nil }
    let current = Total(days(in: period)).characterCount
    return (current - previous) * 100 / previous
  }

  /// 今日か昨日まで続いている、音声入力をした日の数。
  /// `isCapped` は、読んだ日の先頭まで続いていて、それより前にも続いているかもしれないこと
  var currentStreak: (count: Int, isCapped: Bool) {
    let past = days.last?.inputCount == 0 ? days.dropLast() : days[...]
    let count = past.reversed().prefix { $0.inputCount > 0 }.count
    return (count, count > 0 && count == past.count)
  }

  /// 濃淡の段階。0 は音声入力なし、1〜4 は多いほど濃い
  static func level(_ characterCount: Int) -> Int {
    switch characterCount {
    case ..<1: 0
    case ..<600: 1
    case ..<1_200: 2
    case ..<1_800: 3
    default: 4
    }
  }
}
