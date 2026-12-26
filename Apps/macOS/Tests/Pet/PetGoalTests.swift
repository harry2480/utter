import Foundation
import Synchronization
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

  @Test("PET-09: ミッションの経験値は、画面に出していたペットに入る")
  func addsExperienceToShownPet() async {
    for _ in 0..<5 { model.recordInput(characterCount: 60) }
    await model.claim(.dailyInputs5, petID: PetKind.cat.rawValue)
    #expect(snapshot?.records[PetKind.cat.rawValue]?.growth.experience == 60)
    #expect(snapshot?.record.growth.experience == 50)
  }

  @Test("PET-09: 続けて押しても、受け取った知らせは消えず、報酬は1回だけ入る")
  func keepsNoticeWhenPressedTwice() async {
    model.recordInput(characterCount: 60)
    async let first: Void = model.claim(.firstInput)
    async let second: Void = model.claim(.firstInput)
    _ = await (first, second)
    #expect(model.goalNotice == .achievement(.firstInput))
    #expect(snapshot?.points == 51)
  }

  @Test("PET-09: 画面に出した後に日が変わると、理由を知らせ、続いている週の報酬は受け取れる")
  func reportsExpiredMission() async throws {
    // 2026-12-22（火）の昼
    let clock = Clock(Date(timeIntervalSince1970: 1_797_940_800))
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { store },
      calendar: Calendar(identifier: .gregorian), now: { clock.now })
    let petID = PetKind.cat.rawValue
    for _ in 0..<100 { model.recordInput(characterCount: 1) }
    await model.reload()
    clock.advance(days: 1)
    await model.claim(.weeklyInputs, petID: petID)
    #expect(model.goalNotice == .mission(.weeklyInputs))
    // 上の受け取りで今日の値に読み直したので、まだ届いていないだけのときは何も言わない
    await model.claim(.dailyInputs5, petID: petID)
    #expect(model.goalNotice == nil)

    for _ in 0..<5 { model.recordInput(characterCount: 1) }
    await model.reload()
    clock.advance(days: 1)
    await model.claim(.dailyInputs5, petID: petID)
    #expect(model.goalNotice == .expired(.dailyInputs5))
    #expect(model.failure == nil)
  }

  @Test("PET-09: 受け取りに続けて記録を消すと、受け取った知らせも残らない")
  func clearsNoticeAfterRemoval() async {
    model.recordInput(characterCount: 60)
    async let claim: Void = model.claim(.firstInput)
    async let removal: Void = model.removeAll()
    _ = await (claim, removal)
    #expect(model.goalNotice == nil)
    #expect(snapshot?.points == 0)
  }

  @Test("PET-09: 保存を開けないときは、受け取れなかったと知らせる")
  func reportsFailure() async {
    struct Unavailable: Error {}
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { throw Unavailable() },
      calendar: Calendar(identifier: .gregorian))
    await model.claim(.firstInput)
    #expect(model.failure == .goal)
    #expect(model.goalNotice == nil)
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

/// 進められる時計
private final class Clock: Sendable {
  private let date: Mutex<Date>

  init(_ date: Date) { self.date = Mutex(date) }

  var now: Date { date.withLock { $0 } }

  func advance(days: Int) { date.withLock { $0 += Double(days) * 86_400 } }
}
