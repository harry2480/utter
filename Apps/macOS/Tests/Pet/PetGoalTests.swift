import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペット画面のミッションと実績")
@MainActor
struct PetGoalTests {
  private let model: PetGrowthModel

  init() throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true, petID: PetKind.dog.rawValue) },
      openStore: { store }, calendar: Calendar(identifier: .gregorian),
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  private var snapshot: PetGrowthModel.Snapshot? {
    if case .loaded(let snapshot) = model.state { snapshot } else { nil }
  }

  @Test("PET-09: 届いたミッションの報酬を受け取ると、ポイントと選んでいるペットの経験値が増える")
  func claimsMission() async {
    let petID = PetKind.dog.rawValue
    await model.claim(.dailyInputs5, petID: petID)
    #expect(model.goalNotice == nil)
    for _ in 0..<5 { model.recordInput(characterCount: 60) }
    await model.claim(.dailyInputs5, petID: petID)
    #expect(model.goalNotice == .mission(.dailyInputs5))
    #expect(snapshot?.points == 45)
    #expect(snapshot?.record.growth.experience == 110)
    #expect(snapshot?.goals.claimedMissions == [.dailyInputs5])
    await model.claim(.dailyInputs5, petID: petID)
    #expect(model.goalNotice == nil)
    #expect(snapshot?.points == 45)
  }

  @Test("PET-09: 届いた実績の報酬を1回だけ受け取れる")
  func claimsAchievement() async {
    model.recordInput(characterCount: 60)
    await model.claim(.firstInput)
    #expect(model.goalNotice == .achievement(.firstInput))
    #expect(snapshot?.points == 51)
    await model.reload()
    #expect(model.goalNotice == nil)
    await model.claim(.firstInput)
    #expect(snapshot?.points == 51)
  }

  @Test("PET-09: 実績の一覧は、同じ条件のものを1つずつ順に出し、全部受け取ったら最後のものを出す")
  func series() {
    #expect(PetAchievement.series(PetGoalProgress()).prefix(2) == [.firstInput, .characters10K])
    let some = PetGoalProgress(claimedAchievements: [.firstInput, .inputs100, .bond50, .bond90])
    let shown = PetAchievement.series(some)
    #expect(shown.first == .inputs500)
    #expect(shown.contains(.bond90))
    #expect(Set(shown.map(\.metric)).count == shown.count)
    // どの実績も、受け取っていけば必ず一覧に出る
    var claimed: Set<PetAchievement> = []
    for _ in PetAchievement.allCases {
      claimed.formUnion(PetAchievement.series(PetGoalProgress(claimedAchievements: claimed)))
    }
    #expect(claimed == Set(PetAchievement.allCases))
  }

  @Test("PET-09: 実績の名前は重ならない")
  func names() {
    #expect(
      Set(PetAchievement.allCases.map(\.displayName)).count == PetAchievement.allCases.count)
  }
}
