import Testing

@testable import UtterCore

@Suite("ペットの部屋の家具")
struct PetFurnitureTests {
  @Test("PET-10: 家具は、最初から・ポイント・回数・受け取った実績の数で使える")
  func ownsFurniture() {
    let progress = PetItemProgress(points: 500, purchasedFurniture: [.chair])
    #expect(progress.owns(.bed))
    #expect(progress.owns(.chair))
    #expect(!progress.canPurchase(.chair))
    #expect(progress.canPurchase(.computer))
    #expect(!progress.canPurchase(.guitar))
    #expect(!progress.canPurchase(.bed))
    #expect(PetItemProgress(inputCount: 400).owns(.radio))
    #expect(!PetItemProgress(achievementCount: 9).owns(.trophy))
    #expect(PetItemProgress(achievementCount: 10).owns(.trophy))
  }
}
