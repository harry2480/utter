import Foundation
import Testing
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 「使用量」タブの文字数の推移と過去30日の合計（AI-08, #298）
@MainActor
struct DailyCharacterCountsModelTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
  }()

  @Test("音声入力の文字数を日ごとに読み、過去30日の合計を出す")
  func readsDailyCounts() async throws {
    let database = try UtterDatabase.inMemory()
    let store = UsageEventStore(database: database)
    let now = try #require(
      calendar.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 12)))
    for (offset, count) in [(0, 12), (-1, 30), (-40, 100)] {
      try store.record(
        UsageEvent(
          occurredAt: now.addingTimeInterval(TimeInterval(offset) * 86_400), purpose: .dictation,
          outcome: .succeeded, recordingSeconds: 3, characterCount: count),
        calendar: calendar)
    }
    let model = DailyCharacterCountsModel { [calendar] in
      try store.homeUsageStatus(asOf: now, calendar: calendar, isRecordingEnabled: true)
    }
    #expect(model.state == .loading)
    await model.reload()
    guard case .recorded(let summary) = model.state else {
      Issue.record("集計を読めていない")
      return
    }
    #expect(summary.days.count == HomeUsageSummary.dayCount)
    #expect(summary.todayCharacterCount == 12)
    // 30日より前の記録は合計に入れない
    #expect(summary.totalCharacterCount == 42)
  }

  @Test("記録しない設定と、読めなかったときを区別する")
  func notRecordingAndFailure() async {
    struct ReadFailure: Error {}
    let notRecording = DailyCharacterCountsModel { .notRecording }
    await notRecording.reload()
    #expect(notRecording.state == .notRecording)

    let failing = DailyCharacterCountsModel { throw ReadFailure() }
    await failing.reload()
    #expect(failing.state == .failed)
  }
}
