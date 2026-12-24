import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの部屋の保存")
struct PetRoomStoreTests {
  private let database: UtterDatabase
  private let store: PetGrowthStore
  private let day: UsageDate

  init() throws {
    database = try UtterDatabase.inMemory()
    store = PetGrowthStore(database: database)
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

  @Test("PET-10: 模様替えした部屋が残る。全部しまっても最初の部屋に戻らない")
  func savesRoom() throws {
    #expect(try store.room() == .initial)
    var room = PetRoom.initial
    room.remove(.sofa)
    let moved1 = room.move(.bed, toX: 300, y: 240)
    #expect(moved1 == nil)
    room.changeLayer(of: .bed, by: 1)
    room.add(.skyWallpaper)
    #expect(try store.save(room))
    let saved = try store.room()
    #expect(Set(saved.items) == Set(room.items))
    #expect(saved.wallpaper == .skyWallpaper)
    #expect(saved.flooring == .woodFloor)
    #expect(try store.save(PetRoom()))
    #expect(try store.room() == PetRoom())
  }

  @Test("PET-10: まだ使えない家具・置けない場所の家具がある部屋は残さない")
  func rejectsInvalidRoom() throws {
    #expect(try !store.save(PetRoom(items: [.init(.guitar, x: 300, y: 250)])))
    #expect(try !store.save(PetRoom(wallpaper: .nightWallpaper)))
    #expect(try !store.save(PetRoom(items: [.init(.bed, x: 300, y: 20)])))
    #expect(try store.room() == .initial)
  }

  @Test("PET-10: 知らない家具が残っていても、ほかの家具は読める")
  func ignoresUnknownFurniture() throws {
    #expect(try store.save(PetRoom(items: [.init(.bed, x: 300, y: 240)])))
    try database.writer.write {
      try $0.execute(
        sql: "INSERT INTO petRoomItem (furnitureID, x, y, layer) VALUES ('unknown', 1, 1, 0)")
    }
    #expect(try store.room() == PetRoom(items: [.init(.bed, x: 300, y: 240)]))
  }

  @Test("PET-10: 受け取った実績の数を、家具の条件に使う")
  func countsAchievements() throws {
    try store.recordInput(characterCount: 60, petID: "cat", on: day)
    #expect(try store.itemProgress().achievementCount == 0)
    try store.claim(.firstInput, today: day)
    #expect(try store.itemProgress().achievementCount == 1)
  }

  @Test("AC-28: 育成の記録を消すと、交換した家具・部屋・部屋のペットも消える")
  func removesAll() throws {
    try store.recordInput(characterCount: 60 * 400, petID: "cat", on: day)
    try store.purchase(.chair)
    try store.save(PetRoom())
    try store.setInRoom(true, petID: "cat")
    try store.setInRoom(true, petID: "cat")
    try store.setInRoom(true, petID: "dog")
    try store.setInRoom(false, petID: "dog")
    #expect(try store.roomPetIDs() == ["cat"])
    try store.removeAll()
    #expect(try store.itemProgress().purchasedFurniture.isEmpty)
    #expect(try store.room() == .initial)
    #expect(try store.roomPetIDs().isEmpty)
  }
}
