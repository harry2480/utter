import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットのミッションと実績の保存")
struct PetGoalStoreTests {
  private let store: PetGrowthStore
  private let monday: UsageDate
  private let tuesday: UsageDate
  private let nextMonday: UsageDate

  init() throws {
    store = PetGrowthStore(database: try UtterDatabase.inMemory())
    monday = try #require(UsageDate(year: 2026, month: 12, day: 21))
    tuesday = try #require(UsageDate(year: 2026, month: 12, day: 22))
    nextMonday = try #require(UsageDate(year: 2026, month: 12, day: 28))
  }

  private func talk(_ count: Int, on day: UsageDate) throws {
    for _ in 0..<count { try store.recordInput(characterCount: 60, petID: "cat", on: day) }
  }

  @Test("PET-09: 実績の報酬は、届いてから1回だけ受け取れる")
  func claimsAchievement() throws {
    #expect(try !store.claim(.firstInput, today: monday))
    try talk(1, on: monday)
    #expect(try store.claim(.firstInput, today: monday))
    #expect(try !store.claim(.firstInput, today: nextMonday))
    #expect(try store.points() == 51)
    #expect(try store.goalProgress(today: nextMonday).claimedAchievements == [.firstInput])
  }

  @Test("PET-09: 日ごとのミッションは、次の日にまた受け取れる。経験値は選んだペットに足す")
  func claimsDailyMission() throws {
    #expect(try !store.claim(.dailyInputs5, petID: "dog", today: monday))
    try talk(5, on: monday)
    #expect(try store.claim(.dailyInputs5, petID: "dog", today: monday))
    #expect(try !store.claim(.dailyInputs5, petID: "dog", today: monday))
    #expect(try store.points() == 45)
    #expect(try store.record(for: "dog").growth.experience == 60)

    #expect(try !store.claim(.dailyInputs5, petID: "dog", today: tuesday))
    try talk(5, on: tuesday)
    #expect(try store.claim(.dailyInputs5, petID: "dog", today: tuesday))
  }

  @Test("PET-09: 週ごとのミッションは、日ごとの受け取りで印が消えず、次の週にまた受け取れる")
  func claimsWeeklyMission() throws {
    try talk(100, on: monday)
    #expect(try store.claim(.weeklyInputs, petID: "cat", today: monday))
    try talk(5, on: tuesday)
    #expect(try store.claim(.dailyInputs5, petID: "cat", today: tuesday))
    #expect(try !store.claim(.weeklyInputs, petID: "cat", today: tuesday))
    #expect(
      try store.goalProgress(today: tuesday).claimedMissions == [.weeklyInputs, .dailyInputs5])

    #expect(try store.goalProgress(today: nextMonday).week == PetPeriodAmount())
    try talk(100, on: nextMonday)
    #expect(try store.claim(.weeklyInputs, petID: "cat", today: nextMonday))
  }

  @Test("PET-09: 条件の値を、ペットの記録と日ごとの量から数える")
  func progress() throws {
    try talk(2, on: monday)
    try talk(1, on: tuesday)
    try store.recordInput(characterCount: 60, petID: "rabbit", on: tuesday)
    let progress = try store.goalProgress(today: tuesday)
    #expect(progress.today == PetPeriodAmount(characterCount: 120, inputCount: 2, dayCount: 1))
    #expect(progress.week == PetPeriodAmount(characterCount: 240, inputCount: 4, dayCount: 2))
    #expect(progress.eggPetCount == 1)
    #expect(progress.items.raisedPetCount == 2)
    #expect(progress.maximumStage == .baby)
  }

  @Test("PET-05, PET-09: 育成の記録を消すと、受け取った印も消える")
  func removesClaims() throws {
    try talk(1, on: monday)
    try store.claim(.firstInput, today: monday)
    try store.removeAll()
    #expect(try store.goalProgress(today: monday) == PetGoalProgress())
  }
}
