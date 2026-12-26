import Testing

@testable import UtterCore

@Suite("ペットの着せ替えとおやつ")
struct PetItemTests {
  private func days(_ indexes: Int...) -> [UsageDate] { indexes.compactMap(UsageDate.init(index:)) }

  @Test("PET-08: 体の色とオーラのほかは、どの場所にも最初から使えるアイテムがある")
  func freeItemInEverySlot() {
    for slot in PetItem.Slot.allCases where slot != .color && slot != .aura {
      #expect(PetItem.allCases.contains { $0.slot == slot && $0.source == .free })
    }
  }

  @Test("PET-08: 条件に届いたアイテムだけを使え、ポイントのものは交換してから使える")
  func ownership() {
    let empty = PetItemProgress()
    #expect(PetItem.allCases.filter(empty.owns).allSatisfy { $0.source == .free })
    #expect(!PetItemProgress(inputCount: 499).owns(.headphones))
    #expect(PetItemProgress(inputCount: 500).owns(.headphones))
    #expect(PetItemProgress(characterCount: 50_000).owns(.book))
    #expect(PetItemProgress(longestStreak: 30).owns(.crown))
    #expect(!PetItemProgress(dayCount: 29).owns(.sweater))
    #expect(PetItemProgress(dayCount: 30).owns(.sweater))
    #expect(PetItemProgress(maximumBond: 90).owns(.angelWings))
    #expect(PetItemProgress(raisedPetCount: 6).owns(.butterflyWings))
    #expect(!PetItemProgress(points: 9_999).owns(.beret))
    #expect(PetItemProgress(purchased: [.beret]).owns(.beret))
  }

  @Test("PET-08: 足りていて、まだ持っていないものだけを交換できる")
  func purchasable() {
    #expect(!PetItemProgress(points: 319).canPurchase(.beret))
    #expect(PetItemProgress(points: 320).canPurchase(.beret))
    #expect(!PetItemProgress(points: 999, purchased: [.beret]).canPurchase(.beret))
    #expect(!PetItemProgress(points: 9_999).canPurchase(.crown))
  }

  @Test("PET-08: 続いた日数は、月と年をまたいでも数え、間が空いたら数え直す")
  func streak() {
    #expect(PetStreak.longest(in: []) == 0)
    #expect(PetStreak.longest(in: days(20_261_230, 20_261_231, 20_270_101)) == 3)
    #expect(PetStreak.longest(in: days(20_280_301, 20_280_228, 20_280_229)) == 3)
    #expect(PetStreak.longest(in: days(20_261_201, 20_261_202, 20_261_202, 20_261_204)) == 2)
  }
}
