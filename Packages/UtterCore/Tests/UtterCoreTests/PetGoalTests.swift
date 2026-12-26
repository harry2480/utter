import Testing

@testable import UtterCore

@Suite("ペットのミッションと実績")
struct PetGoalTests {
  @Test("PET-09: 育て始める前は、どの実績とミッションにも届かない")
  func nothingAtStart() {
    let progress = PetGoalProgress()
    #expect(PetAchievement.allCases.allSatisfy { !progress.isAchieved($0) })
    #expect(PetMission.allCases.allSatisfy { !progress.isAchieved($0) })
  }

  @Test("PET-09: 条件に届くと受け取れ、受け取った後はもう受け取れない")
  func claimable() {
    var progress = PetGoalProgress(
      items: PetItemProgress(inputCount: 99, characterCount: 10_000, longestStreak: 14),
      maximumLevel: 19, maximumStage: .growing, eggPetCount: 3)
    #expect(!progress.canClaim(.inputs100))
    #expect(!progress.canClaim(.level20))
    #expect(!progress.canClaim(.finalEvolution))
    for achievement in [PetAchievement.characters10K, .streak14, .firstEvolution, .eggPets3] {
      #expect(progress.canClaim(achievement))
    }
    progress.claimedAchievements = [.streak14]
    #expect(progress.isAchieved(.streak14))
    #expect(!progress.canClaim(.streak14))
  }

  @Test("PET-09: アイテムの実績は、届く数のアイテムがある")
  func itemGoalsAreReachable() {
    #expect(PetAchievement.items30.goal <= PetItem.allCases.count)
  }

  @Test("PET-09: 日ごとのミッションは今日、週ごとのミッションは今週の量で決まる")
  func missions() {
    let progress = PetGoalProgress(
      today: PetPeriodAmount(characterCount: 1_000, inputCount: 5, dayCount: 1),
      week: PetPeriodAmount(characterCount: 19_999, inputCount: 100, dayCount: 5))
    #expect(
      PetMission.allCases.filter(progress.isAchieved)
        == [.dailyInputs5, .dailyCharacters, .weeklyDays, .weeklyInputs])
  }

  @Test(
    "PET-09: 週は月曜に始まり、月と年をまたぐ",
    arguments: [
      (20_261_221, 20_261_221), (20_261_227, 20_261_221), (20_261_228, 20_261_228),
      (20_270_103, 20_261_228), (20_280_301, 20_280_228),
    ])
  func monday(day: Int, expected: Int) {
    #expect(UsageDate(index: day)?.monday?.index == expected)
  }
}
