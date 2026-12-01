import Foundation
import Observation
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「ホーム」画面の状態（WIN-04, AI-08, #313）。
///
/// 集計（`HomeUsageStatus`, #312）から、画面に出す文字と数を作る。数と日付だけを持ち、発話の本文は持たない
enum HomeScreenState: Equatable, Sendable {
  /// 読み込み中（開いた直後）
  case loading
  /// 「統計を記録する」がオフ
  case notRecording
  /// 記録した文字数
  case recorded(HomeUsageOverview)
  /// データベースを読めなかった
  case failed

  /// 挨拶。名前は出さない
  static let greeting = "おかえりなさい"

  init(status: HomeUsageStatus, calendar: Calendar) {
    switch status {
    case .notRecording:
      self = .notRecording
    case .recorded(let summary):
      self = .recorded(HomeUsageOverview(summary: summary, calendar: calendar))
    }
  }
}

/// 今日の文字数・30日の推移・連続日数（#313）
struct HomeUsageOverview: Equatable, Sendable {
  /// 推移の棒1本（1日）
  struct Bar: Equatable, Sendable, Identifiable {
    let date: UsageDate
    /// グラフの横軸に置く日時（その日の正午）
    let day: Date
    let characterCount: Int

    var id: UsageDate { date }
  }

  let todayCharacterCount: Int
  let streakDays: Int
  let totalCharacterCount: Int
  /// 古い順で、最後が今日
  let bars: [Bar]

  init(summary: HomeUsageSummary, calendar: Calendar) {
    todayCharacterCount = summary.todayCharacterCount
    streakDays = summary.streakDays
    totalCharacterCount = summary.totalCharacterCount
    // `UsageDate` は西暦の年を持つため、端末の暦（和暦など）ではなくグレゴリオ暦で日時にする。タイムゾーンは渡した暦に揃える
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    bars = summary.days.compactMap { day in
      let components = DateComponents(
        year: day.date.year, month: day.date.month, day: day.date.day, hour: 12)
      guard let date = gregorian.date(from: components) else { return nil }
      return Bar(date: day.date, day: date, characterCount: day.characterCount)
    }
  }

  /// 今日の文字数（例：「1,234 文字」）
  var todayText: String {
    "\(Self.formatted(todayCharacterCount)) 文字"
  }

  /// 連続日数（例：「3 日」）
  var streakText: String {
    "\(Self.formatted(streakDays)) 日"
  }

  /// 30日の合計（例：「12,345 文字」）
  var totalText: String {
    "\(Self.formatted(totalCharacterCount)) 文字"
  }

  /// 期間（例：「11月3日〜12月2日」）
  var periodText: String {
    guard let first = bars.first?.date, let last = bars.last?.date else { return "" }
    return "\(Self.monthDay(first))〜\(Self.monthDay(last))"
  }

  /// グラフの代替テキスト（VoiceOver）。期間と合計を読む
  var chartAccessibilityLabel: String {
    "過去\(bars.count)日の文字数の棒グラフ、\(periodText)"
  }

  var chartAccessibilityValue: String {
    "合計 \(totalText)"
  }

  /// まだ1日も記録がない
  var isEmpty: Bool {
    totalCharacterCount == 0
  }

  private static func monthDay(_ date: UsageDate) -> String {
    "\(date.month)月\(date.day)日"
  }

  /// 3桁ごとに区切る。端末の言語設定に左右されないよう、日本語の書式に固定する
  private static func formatted(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: "ja_JP")))
  }
}

/// 本体ウィンドウの「ホーム」画面の読み込み（WIN-04, AI-08, #313）。
///
/// 画面を出すたびに記録（`usageEvent` 表）を読み直す。読むだけで、記録・送信はしない
@MainActor
@Observable
final class HomeScreenModel {
  private(set) var state: HomeScreenState = .loading

  private let calendar: Calendar
  private let load: @MainActor () async throws -> HomeUsageStatus
  /// 読み込みを重ねて呼んだとき、最後に始めた読み込みの結果だけを出すための番号
  private var generation = 0

  /// - Parameters:
  ///   - calendar: 日の並びとグラフの日付に使う暦。集計（`load`）に渡すのと同じもの
  ///   - load: 集計を読む
  init(calendar: Calendar, load: @escaping @MainActor () async throws -> HomeUsageStatus) {
    self.calendar = calendar
    self.load = load
  }

  /// 集計を読み直す。読み直す間は前の結果を出したままにする
  func reload() async {
    generation += 1
    let current = generation
    let next: HomeScreenState
    do {
      next = HomeScreenState(status: try await load(), calendar: calendar)
    } catch {
      next = .failed
    }
    guard current == generation else { return }
    state = next
  }
}
