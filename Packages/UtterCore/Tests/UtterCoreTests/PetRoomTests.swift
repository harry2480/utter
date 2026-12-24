import Testing

@testable import UtterCore

@Suite("ペットの部屋")
struct PetRoomTests {
  @Test("PET-10: 最初の部屋は、最初から使える家具だけを、置ける場所に置いている")
  func initialRoom() {
    let room = PetRoom.initial
    #expect(room.items.allSatisfy { room.problem(with: $0) == nil })
    #expect(room.furniture.allSatisfy { PetItemProgress().owns($0) })
  }

  @Test("PET-10: 家具は全部いっしょに置ける。同じ家具は2つ置けない")
  func addsEverything() {
    var room = PetRoom.initial
    for furniture in PetFurniture.allCases where !room.furniture.contains(furniture) {
      let added = room.add(furniture)
      #expect(added, "\(furniture)")
      let addedTwice = room.add(furniture)
      #expect(!addedTwice)
    }
    #expect(room.items.allSatisfy { room.problem(with: $0) == nil })
    #expect(room.items.count == 19)
    // 壁紙と床は1つだけで、最後に選んだものになる
    #expect(room.wallpaper == .nightWallpaper)
    #expect(room.flooring == .grassFloor)
  }

  @Test("PET-10: 壁に掛けるものは壁、床に置くものは床にだけ置け、重なる場所には動かせない")
  func movesOnlyToValidPlaces() {
    var room = PetRoom(items: [.init(.clock, x: 340, y: 62), .init(.bed, x: 110, y: 232)])
    let before = room
    let moved1 = room.move(.clock, toX: 340, y: 250)
    #expect(moved1 == .notOnWall)
    let moved2 = room.move(.bed, toX: 110, y: 100)
    #expect(moved2 == .notOnFloor)
    let moved3 = room.move(.bed, toX: 110, y: 300)
    #expect(moved3 == .notOnFloor)
    let moved4 = room.move(.bed, toX: 5, y: 232)
    #expect(moved4 == .outside)
    let moved5 = room.move(.clock, toX: 340, y: 10)
    #expect(moved5 == .outside)
    #expect(room == before)
    let moved6 = room.move(.bed, toX: 400, y: 240)
    #expect(moved6 == nil)
    #expect(room.items.last == .init(.bed, x: 400, y: 240))

    room.add(.sofa)
    let moved7 = room.move(.sofa, toX: 420, y: 245)
    #expect(moved7 == .overlaps(.bed))
    // 奥と手前なら重なってよく、ラグはどれとも重なってよい
    let moved8 = room.move(.sofa, toX: 420, y: 270)
    #expect(moved8 == nil)
    room.add(.rug)
    let moved9 = room.move(.rug, toX: 400, y: 245)
    #expect(moved9 == nil)
  }

  @Test("PET-10: 手前の家具ほど後に描き、ラグはいつも下に敷く")
  func ordersFromBack() {
    var room = PetRoom(items: [
      .init(.sofa, x: 300, y: 270), .init(.rug, x: 300, y: 270), .init(.bed, x: 300, y: 232),
    ])
    #expect(room.itemsFromBack.map(\.furniture) == [.rug, .bed, .sofa])
    room.changeLayer(of: .bed, by: 2)
    #expect(room.itemsFromBack.map(\.furniture) == [.rug, .sofa, .bed])
    room.changeLayer(of: .rug, by: 10)
    #expect(room.itemsFromBack.first?.furniture == .rug)
    room.remove(.bed)
    #expect(room.items.count == 2)
  }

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
