import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの活動記録")
struct PetActivityTests {
  /// 2026-12-25 は金曜
  private func activity(_ records: [(Int, Int)]) throws -> PetActivity {
    PetActivity(
      records: records.map { PetDay(dayIndex: $0.0, characterCount: $0.1, inputCount: 1) },
      today: try #require(UsageDate(year: 2026, month: 12, day: 25)))
  }

  @Test("PET-11: 期間の合計と、前の同じ長さの期間との増減を出す")
  func totals() throws {
    let activity = try activity([
      (2026_12_18, 200), (2026_12_19, 100), (2026_12_25, 200),
    ])
    let total = PetActivity.Total(activity.days(in: .week))
    #expect(total.characterCount == 300)
    #expect(total.inputCount == 2)
    #expect(total.dayCount == 2)
    #expect(activity.change(in: .week) == 50)
    #expect(activity.change(in: .month) == nil)
    #expect(try self.activity([(2026_12_18, 200), (2026_12_25, 50)]).change(in: .week) == -75)
  }

  @Test("PET-11: 前の期間は、今の期間の最初の日の前日までにする")
  func periodBoundaries() throws {
    let month = try activity([(2026_11_25, 100), (2026_11_26, 50), (2026_12_25, 200)])
    #expect(month.change(in: .month) == 150)
    let quarter = try activity([(2026_09_26, 100), (2026_09_27, 50), (2026_12_25, 200)])
    #expect(quarter.change(in: .quarter) == 150)
  }

  @Test("PET-11: 10 倍に届かない増え方を、900% に切り上げない")
  func changeBelowTenfold() throws {
    #expect(try activity([(2026_12_18, 1_000), (2026_12_25, 9_999)]).change(in: .week) == 899)
    #expect(try activity([(2026_12_18, 1_000), (2026_12_25, 10_000)]).change(in: .week) == 900)
  }

  @Test("PET-11: 続けた日は、今日まだ入れていなければ昨日までを数え、間が空くと切れる")
  func streak() throws {
    #expect(try activity([(2026_12_23, 1), (2026_12_24, 1)]).currentStreak.count == 2)
    #expect(
      try activity([(2026_12_23, 1), (2026_12_24, 1), (2026_12_25, 1)]).currentStreak.count == 3)
    #expect(try activity([(2026_12_23, 1)]).currentStreak.count == 0)
  }

  @Test("PET-11: 読んだ日の先頭まで続いているときだけ、それ以上かもしれないとする")
  func cappedStreak() throws {
    let all = try activity([]).days.map { ($0.day.index, 1) }
    #expect(try activity(all).currentStreak == (180, true))
    #expect(try activity(all.dropLast()).currentStreak == (179, true))
    #expect(try activity(Array(all.dropFirst())).currentStreak == (179, false))
  }

  @Test("PET-11: 日ごとの濃さは月曜から並べ、今週は今日までにする")
  func weeks() throws {
    let activity = try activity([])
    #expect(activity.days.count == PetActivity.dayCount)
    #expect(activity.weeks.count == PetActivity.weekCount)
    #expect(activity.weeks.dropLast().allSatisfy { $0.count == 7 })
    #expect(activity.weeks.last?.map(\.day.index) == Array(2026_12_21...2026_12_25))
    #expect([0, 1, 599, 600, 1_800].map(PetActivity.level) == [0, 1, 1, 2, 4])
  }
}
