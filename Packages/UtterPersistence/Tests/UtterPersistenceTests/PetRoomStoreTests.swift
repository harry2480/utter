import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの部屋の保存")
struct PetRoomStoreTests {
  private let database: UtterDatabase
  private let store: PetGrowthStore

  init() throws {
    database = try UtterDatabase.inMemory()
    store = PetGrowthStore(database: database)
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

  @Test("AC-28: 育成の記録を消すと、部屋と部屋のペットも消える")
  func removesAll() throws {
    try store.save(PetRoom())
    try store.setInRoom(true, petID: "cat")
    try store.setInRoom(true, petID: "cat")
    try store.setInRoom(true, petID: "dog")
    try store.setInRoom(false, petID: "dog")
    #expect(try store.roomPetIDs() == ["cat"])
    try store.removeAll()
    #expect(try store.room() == .initial)
    #expect(try store.roomPetIDs().isEmpty)
  }
}
