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
    #expect(room.items.count == PetFurniture.allCases.filter { $0.size > 0 }.count)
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
    // いちばん奥でも、足が床の線より上に浮かない
    let floating = room.move(.bed, toX: 110, y: 145)
    #expect(floating == .notOnFloor)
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
    // 1回で、重なっている家具を1つ追い越す
    let forward = room.bringForward(.bed)
    #expect(forward)
    #expect(room.itemsFromBack.map(\.furniture) == [.rug, .sofa, .bed])
    let backward = room.sendBackward(.bed)
    #expect(backward)
    #expect(room.itemsFromBack.map(\.furniture) == [.rug, .bed, .sofa])
    // ラグより奥へは下がらず、ラグも手前に出ない
    let belowRug = room.sendBackward(.bed)
    let rugForward = room.bringForward(.rug)
    #expect(!belowRug && !rugForward)
    // 壁に掛けたものは、床の家具より手前に出ない
    room.add(.window)
    let onWall = room.move(.window, toX: 300, y: 130)
    #expect(onWall == nil)
    let windowForward = room.bringForward(.window)
    #expect(!windowForward)
    #expect(room.itemsFromBack.first?.furniture == .window)
    room.remove(.window)
    room.remove(.bed)
    #expect(room.items.count == 2)
  }

  @Test("PET-10: 続けて前後を入れ替えても、1回で追い越す家具は1つだけ")
  func passesOneAtATime() {
    var room = PetRoom(items: [
      .init(.bed, x: 300, y: 182), .init(.sofa, x: 300, y: 208), .init(.desk, x: 300, y: 235),
    ])
    func order() -> [PetFurniture] { room.itemsFromBack.map(\.furniture) }
    #expect(order() == [.bed, .sofa, .desk])
    room.bringForward(.bed)
    #expect(order() == [.sofa, .bed, .desk])
    room.bringForward(.bed)
    #expect(order() == [.sofa, .desk, .bed])
    room.bringForward(.sofa)
    #expect(order() == [.desk, .sofa, .bed])
    room.sendBackward(.bed)
    #expect(order() == [.desk, .bed, .sofa])
    room.sendBackward(.sofa)
    #expect(order() == [.desk, .sofa, .bed])
    room.sendBackward(.sofa)
    #expect(order() == [.sofa, .desk, .bed])
  }

  @Test("PET-10: 壁に掛けるものどうしは重ならない")
  func separatesWallItems() {
    var room = PetRoom.initial
    let onWindow = room.move(.clock, toX: 200, y: 78)
    #expect(onWindow == .overlaps(.window))
    room.add(.picture)
    room.add(.starMobile)
    let wall = room.items.filter { $0.furniture.placement == .wall }
    #expect(wall.count == 4)
    for item in wall {
      for other in wall where other != item {
        let distance = max(abs(item.x - other.x), abs(item.y - other.y))
        // 枠の余白の分だけは近づいてよい
        #expect(Double(distance) >= Double(item.furniture.size + other.furniture.size) * 0.45)
      }
    }
  }

  @Test("PET-10: 同じ家具を2つ渡しても1つだけ残し、壁紙と床は家具として置かない")
  func dropsInvalidItems() {
    let room = PetRoom(
      items: [
        .init(.bed, x: 300, y: 240), .init(.bed, x: 500, y: 240), .init(.woodFloor, x: 1, y: 1),
      ],
      wallpaper: .bed, flooring: .skyWallpaper)
    #expect(room == PetRoom(items: [.init(.bed, x: 300, y: 240)]))
  }
}
