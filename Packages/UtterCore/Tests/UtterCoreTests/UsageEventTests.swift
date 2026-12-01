import Foundation
import Testing

@testable import UtterCore

struct UsageEventTests {
  private func makeEvent(model: String = "secret-model-name") -> UsageEvent {
    UsageEvent(
      occurredAt: Date(timeIntervalSince1970: 1_800_000_000), purpose: .refinement,
      destination: .claude, model: model, inputTokens: 120, outputTokens: 45,
      estimatedCost: UsageEvent.EstimatedCost(
        amount: Decimal(string: "0.0123")!, currencyCode: "USD",
        priceTableUpdatedOn: UsageDate(year: 2026, month: 11, day: 1)!),
      outcome: .fellBack(.timeout), recordingSeconds: 3.5, characterCount: 42)
  }

  @Test("AI-08: 文字列表現とリフレクションには区分と数だけを出し、モデル名を出さない")
  func descriptionHasOnlyNumbers() {
    let event = makeEvent()
    let description = event.description
    let reflected = String(reflecting: event)
    let dumped = { () -> String in
      var text = ""
      dump(event, to: &text)
      return text
    }()

    for text in [description, reflected, dumped] {
      #expect(!text.contains("secret-model-name"))
    }
    #expect(
      description
        == "UsageEvent(purpose: refinement, destination: claude, outcome: fellBack(timeout), "
        + "inputTokens: 120, outputTokens: 45, audioSeconds: nil, estimatedCost: 0.0123 USD, "
        + "recordingSeconds: 3.5, characterCount: 42)")
  }

  @Test("AI-08: 結果の区分の文字列表現")
  func outcomeDescription() {
    #expect(UsageEvent.Outcome.succeeded.description == "succeeded")
    #expect(UsageEvent.Outcome.fellBack(nil).description == "fellBack(nil)")
    #expect(UsageEvent.Outcome.failed(.budgetExceeded).description == "failed(budgetExceeded)")
    #expect(UsageEvent.Outcome.cancelled.description == "cancelled")
  }

  @Test("AI-08: 日付は範囲を確かめ、通し番号と行き来できる")
  func usageDate() throws {
    let day = try #require(UsageDate(year: 2026, month: 12, day: 31))
    #expect(day.index == 20_261_231)
    #expect(UsageDate(index: day.index) == day)
    #expect(UsageDate(year: 2026, month: 13, day: 1) == nil)
    #expect(UsageDate(year: 2026, month: 1, day: 0) == nil)
    #expect(UsageDate(year: 0, month: 1, day: 1) == nil)
    #expect(try #require(UsageDate(year: 2026, month: 1, day: 2)) < day)
  }

  @Test("AI-08: 日の区切りは渡した暦（タイムゾーン）で決める")
  func usageDateUsesCalendar() throws {
    // 2026-11-30T15:30:00Z は東京では 12月1日、UTC では 11月30日
    let date = Date(timeIntervalSince1970: 1_796_052_600)
    var tokyo = Calendar(identifier: .gregorian)
    tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = try #require(TimeZone(identifier: "UTC"))

    #expect(UsageDate(date, in: tokyo) == UsageDate(year: 2026, month: 12, day: 1))
    #expect(UsageDate(date, in: utc) == UsageDate(year: 2026, month: 11, day: 30))
  }

  @Test("AI-08: テスト用の記録の口は受け取った順に残す")
  func stubRecorderKeepsEvents() async {
    let stub = StubUsageEventRecorder()
    await stub.record(makeEvent(model: "a"))
    await stub.record(makeEvent(model: "b"))
    #expect(await stub.events.map(\.model) == ["a", "b"])
  }
}
