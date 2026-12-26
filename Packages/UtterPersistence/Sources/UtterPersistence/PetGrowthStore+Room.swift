import GRDB
import UtterCore

/// 部屋の保存（PET-10）。残すのは、交換した家具と、家具の置き方と、部屋に入れたペットだけ
extension PetGrowthStore {
  /// ポイントと交換する。足りない・もう持っているときは何も書かない
  /// - Returns: 交換したか
  @discardableResult
  public func purchase(_ furniture: PetFurniture) throws -> Bool {
    try database.writer.write { db in
      guard case .points(let price) = furniture.source,
        try Self.itemProgress(in: db).canPurchase(furniture)
      else { return false }
      try Self.spend(price, in: db)
      try db.execute(
        sql: "INSERT INTO petFurniture (furnitureID) VALUES (?)", arguments: [furniture.rawValue])
      return true
    }
  }

  /// 今の部屋。模様替えをしていなければ最初の部屋。知らない家具（新しい版で足したもの）は出さない
  public func room() throws -> PetRoom {
    let rows = try database.writer.read {
      // 奥行きが同じ家具は、置いた順に描く
      try Row.fetchAll($0, sql: "SELECT * FROM petRoomItem ORDER BY rowid")
    }
    guard !rows.isEmpty else { return .initial }
    let items = rows.compactMap { row in
      PetFurniture(rawValue: row["furnitureID"]).map {
        PetRoom.Item($0, x: row["x"], y: row["y"], layer: row["layer"])
      }
    }
    func surface(_ placement: PetFurniture.Placement) -> PetFurniture? {
      items.first { $0.furniture.placement == placement }?.furniture
    }
    return PetRoom(
      items: items.filter { $0.furniture.size > 0 },
      wallpaper: surface(.wallpaper) ?? .creamWallpaper, flooring: surface(.flooring) ?? .woodFloor)
  }

  /// 模様替えした部屋を残す。まだ使えない家具・置けない場所の家具があれば何も書かない
  /// - Returns: 残したか
  @discardableResult
  public func save(_ room: PetRoom) throws -> Bool {
    try database.writer.write { db in
      let progress = try Self.itemProgress(in: db)
      guard room.furniture.allSatisfy(progress.owns),
        room.items.allSatisfy({ room.problem(with: $0) == nil })
      else { return false }
      try db.execute(sql: "DELETE FROM petRoomItem")
      // 壁紙と床も同じ表に入れる。どちらも必ずあるので、家具を全部しまっても「模様替えなし」と区別できる
      let surfaces = [room.wallpaper, room.flooring].map { PetRoom.Item($0, x: 0, y: 0) }
      for item in room.items + surfaces {
        try db.execute(
          sql: "INSERT INTO petRoomItem (furnitureID, x, y, layer) VALUES (?, ?, ?, ?)",
          arguments: [item.furniture.rawValue, item.x, item.y, item.layer])
      }
      return true
    }
  }

  /// 部屋に入れたペット。画面の端のペットとは別に選ぶ
  public func roomPetIDs() throws -> Set<String> {
    try database.writer.read { try Set(String.fetchAll($0, sql: "SELECT petID FROM petRoomPet")) }
  }

  /// `petID` のペットを部屋に入れるか、部屋から出す
  public func setInRoom(_ isInRoom: Bool, petID: String) throws {
    try database.writer.write {
      try $0.execute(
        sql: isInRoom
          ? "INSERT OR IGNORE INTO petRoomPet (petID) VALUES (?)"
          : "DELETE FROM petRoomPet WHERE petID = ?",
        arguments: [petID])
    }
  }
}
