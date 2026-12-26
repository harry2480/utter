import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの着せ替えとおやつの保存")
struct PetItemStoreTests {
  private let store: PetGrowthStore
  private let day: UsageDate

  init() throws {
    store = PetGrowthStore(database: try UtterDatabase.inMemory())
    day = try #require(UsageDate(year: 2026, month: 12, day: 24))
  }

  /// `points` ポイントをためる（60 文字で 1 ポイント）
  private func earn(_ points: Int) throws {
    try store.recordInput(characterCount: 60 * points, petID: "cat", on: day)
  }

  @Test("PET-08: 交換すると、その分だけポイントが減り、2回は交換しない")
  func purchases() throws {
    #expect(try !store.purchase(.beret))
    try earn(700)
    #expect(try store.purchase(.beret))
    #expect(try !store.purchase(.beret))
    #expect(try store.points() == 380)
    #expect(try store.itemProgress().purchased == [.beret])
  }

  @Test("PET-08: 使えるアイテムだけをペットごとに付け、同じ場所のものは入れ替わる")
  func equips() throws {
    #expect(try !store.equip(.beret, petID: "cat"))
    try earn(320)
    try store.purchase(.beret)
    #expect(try store.equip(.strawHat, petID: "cat"))
    #expect(try store.equip(.roundGlasses, petID: "cat"))
    #expect(try store.equip(.beret, petID: "cat"))
    #expect(try store.outfit(for: "cat") == [.beret, .roundGlasses])
    #expect(try store.outfit(for: "dog").isEmpty)
    #expect(try store.outfits() == ["cat": [.beret, .roundGlasses]])
    try store.unequip(.head, petID: "cat")
    #expect(try store.outfit(for: "cat") == [.roundGlasses])
  }

  @Test("PET-08: おやつはポイントを使って親密度を増やし、上限のときと足りないときは減らさない")
  func feeds() throws {
    #expect(try !store.feed(.cookie, petID: "cat"))
    try earn(2_000)
    let bond = try store.record(for: "cat").growth.bond
    #expect(try store.feed(.cake, petID: "cat"))
    #expect(try store.points() == 1_850)
    #expect(try store.record(for: "cat").growth.bond == bond + 15)
    // 1回で1以上増えるので、多くても上限の回数で届く
    for _ in 0..<PetGrowth.maximumBond
    where try store.record(for: "cat").growth.bond < PetGrowth.maximumBond {
      try #require(try store.feed(.cake, petID: "cat"))
    }
    #expect(try store.record(for: "cat").growth.bond == PetGrowth.maximumBond)
    let points = try store.points()
    #expect(try !store.feed(.cookie, petID: "cat"))
    #expect(try store.points() == points)
  }

  @Test("PET-08: 条件の値を、日ごとの量とペットの記録から数える")
  func progress() throws {
    let next = try #require(UsageDate(year: 2026, month: 12, day: 25))
    try store.recordInput(characterCount: 10, petID: "cat", on: day)
    try store.recordInput(characterCount: 20, petID: "dog", on: next)
    let progress = try store.itemProgress()
    #expect(progress.inputCount == 2)
    #expect(progress.characterCount == 30)
    #expect(progress.dayCount == 2)
    #expect(progress.longestStreak == 2)
    #expect(progress.maximumBond == 6)
    #expect(progress.raisedPetCount == 2)
  }

  @Test("PET-05, PET-08: 育成の記録を消すと、交換したアイテムと着せ替えも消える")
  func removesItems() throws {
    try earn(320)
    try store.purchase(.beret)
    try store.equip(.beret, petID: "cat")
    try store.removeAll()
    #expect(try store.itemProgress() == PetItemProgress())
    #expect(try store.outfit(for: "cat").isEmpty)
  }
}
