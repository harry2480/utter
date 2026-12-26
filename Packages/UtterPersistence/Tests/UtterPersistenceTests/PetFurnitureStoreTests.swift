import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの部屋の家具の保存")
struct PetFurnitureStoreTests {
  private let store: PetGrowthStore
  private let day: UsageDate

  init() throws {
    store = PetGrowthStore(database: try UtterDatabase.inMemory())
    day = try #require(UsageDate(year: 2026, month: 12, day: 25))
  }

  @Test("PET-10: 家具はポイントと1回だけ交換でき、着せ替えのアイテムとは混ざらない")
  func purchases() throws {
    #expect(try !store.purchase(.chair))
    try store.recordInput(characterCount: 60 * 400, petID: "cat", on: day)
    #expect(try store.purchase(.chair))
    #expect(try !store.purchase(.chair))
    #expect(try store.points() == 240)
    #expect(try !store.purchase(.bed))
    let progress = try store.itemProgress()
    #expect(progress.purchasedFurniture == [.chair])
    #expect(progress.purchased.isEmpty)
  }

  @Test("PET-10: 受け取った実績の数を、家具の条件に使う")
  func countsAchievements() throws {
    try store.recordInput(characterCount: 60, petID: "cat", on: day)
    #expect(try store.itemProgress().achievementCount == 0)
    try store.claim(.firstInput, today: day)
    #expect(try store.itemProgress().achievementCount == 1)
  }

  @Test("AC-28: 育成の記録を消すと、交換した家具も消える")
  func removesAll() throws {
    try store.recordInput(characterCount: 60 * 400, petID: "cat", on: day)
    try store.purchase(.chair)
    try store.removeAll()
    #expect(try store.itemProgress().purchasedFurniture.isEmpty)
  }
}
