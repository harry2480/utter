import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの日記の画面")
@MainActor
struct PetDiaryEntryTests {
  private func entry(
    _ month: Int, _ day: Int, characters: Int, events: [PetEvent] = []
  ) throws -> PetDiaryDay {
    PetDiaryDay(
      day: try #require(UsageDate(year: 2026, month: month, day: day)),
      characterCount: characters, inputCount: characters > 0 ? 1 : 0, events: events)
  }

  @Test("PET-11: 一言は、成長・交換・使った量の順で決める")
  func messages() throws {
    let amounts = try [0, 899, 900, 1_699, 1_700].map { try entry(12, 1, characters: $0).message }
    #expect(Set(amounts).count == 4)
    #expect(amounts[2] == amounts[3])
    let gift = try entry(12, 1, characters: 5_000, events: [.item(.beret)])
    let growth = try entry(
      12, 1, characters: 5_000, events: [.item(.beret), .hatched(petID: "owl")])
    #expect(gift.message == "新しいものをもらったよ。ありがとう！")
    #expect(growth.message == "今日は特別な日。ずっとおぼえているよ。")
    #expect(!gift.isMemorable)
    #expect(growth.isMemorable)
    #expect(try entry(12, 1, characters: 1, events: [.achievement(.firstInput)]).isMemorable)
  }

  @Test("PET-11: 消した自作のペットには番号を付けず、最終進化の言葉を重ねない")
  func eventTexts() {
    let kept = CustomPetID()
    let removed = CustomPetID()
    func text(_ event: PetEvent) -> String {
      event.text(
        petName: { PetEvent.petName($0, customPets: [kept]) { _ in "自作 1" } },
        itemName: { _ in "ベレー帽" })
    }
    #expect(text(.reachedLevel(petID: kept.rawValue, level: 5)) == "自作 1がレベル 5 になりました")
    #expect(
      text(.reachedLevel(petID: removed.rawValue, level: 5)) == "削除した自作のペットがレベル 5 になりました")
    #expect(text(.evolved(petID: "cat", stage: .growing)) == "ねこが成長期に進化しました")
    #expect(text(.evolved(petID: "cat", stage: .final)) == "ねこが最終進化しました")
    #expect(text(.item(.beret)) == "ベレー帽と交換しました")
    #expect(text(.season(.item(.beret))) == "季節のイベントでベレー帽をもらいました")
    #expect(text(.season(.points(500))) == "季節のイベントで500 ポイントをもらいました")
  }

  @Test("PET-11: 月ごとに合計し、音声入力のなかった日と月は数えない")
  func summarizesMonths() throws {
    let days = try [
      entry(12, 3, characters: 200), entry(12, 2, characters: 200),
      entry(12, 1, characters: 0, events: [.item(.beret)]), entry(11, 30, characters: 50),
      entry(10, 1, characters: 0, events: [.item(.beret)]),
    ]
    let months = PetMonthSummary.summaries(of: days)
    #expect(months.map(\.month) == [12, 11])
    #expect(months.map(\.characterCount) == [400, 50])
    #expect(months.map(\.dayCount) == [2, 1])
    #expect(months.first?.bestDay == days.first)
    #expect(PetMonthSummary.summaries(of: Array(days.suffix(1))).isEmpty)
  }

  @Test("PET-11: 日付は曜日と一緒に出し、日記は先月の1日から読む")
  func dates() async throws {
    let day = try #require(UsageDate(year: 2026, month: 12, day: 25))
    #expect(day.diaryTitle == "12月25日(金)")
    let january = try #require(UsageDate(year: 2027, month: 1, day: 31))
    #expect(january.startOfPreviousMonth == UsageDate(year: 2026, month: 12, day: 1))

    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let calendar = Calendar(identifier: .gregorian)
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12)))
    for index in [20_261_031, 20_261_101, 20_261_225] {
      let day = try #require(UsageDate(index: index))
      try store.recordInput(characterCount: 60, petID: "cat", on: day)
    }
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { store }, calendar: calendar,
      now: { now })
    await model.reload()
    guard case .loaded(let snapshot) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(snapshot.diary.map(\.day.index) == [20_261_225, 20_261_101])
  }
}
