import GRDB
import UtterCore

/// 着せ替えとおやつの保存（PET-08）。
/// 残すのは交換したアイテムと、ペットごとに付けているアイテムだけ。条件のあるアイテムを使えるかは、毎回記録から決める
extension PetGrowthStore {
  public func itemProgress() throws -> PetItemProgress {
    try database.writer.read { try Self.itemProgress(in: $0) }
  }

  /// ポイントと交換する。足りない・もう持っているときは何も書かない
  /// - Returns: 交換したか
  @discardableResult
  public func purchase(_ item: PetItem) throws -> Bool {
    try database.writer.write { db in
      guard case .points(let price) = item.source,
        try Self.itemProgress(in: db).canPurchase(item)
      else { return false }
      try Self.spend(price, in: db)
      try db.execute(sql: "INSERT INTO petItem (itemID) VALUES (?)", arguments: [item.rawValue])
      return true
    }
  }

  /// `petID` のペットに付ける。同じ場所に付けていたものは外す。まだ使えないアイテムなら何も書かない
  /// - Returns: 付けたか
  @discardableResult
  public func equip(_ item: PetItem, petID: String) throws -> Bool {
    try database.writer.write { db in
      guard try Self.itemProgress(in: db).owns(item) else { return false }
      try db.execute(
        sql: "INSERT OR REPLACE INTO petOutfit (petID, slot, itemID) VALUES (?, ?, ?)",
        arguments: [petID, item.slot.rawValue, item.rawValue])
      return true
    }
  }

  /// `slot` に付けているものを外す
  public func unequip(_ slot: PetItem.Slot, petID: String) throws {
    try database.writer.write {
      try $0.execute(
        sql: "DELETE FROM petOutfit WHERE petID = ? AND slot = ?",
        arguments: [petID, slot.rawValue])
    }
  }

  /// `petID` のペットが付けているアイテム。知らないアイテム（新しい版で足したもの）は出さない
  public func outfit(for petID: String) throws -> Set<PetItem> {
    try database.writer.read {
      try Set(
        String.fetchAll(
          $0, sql: "SELECT itemID FROM petOutfit WHERE petID = ?", arguments: [petID]
        ).compactMap(PetItem.init(rawValue:)))
    }
  }

  /// ペットごとに付けているアイテム。何も付けていないペットは入らない
  public func outfits() throws -> [String: Set<PetItem>] {
    try database.writer.read {
      try Row.fetchAll($0, sql: "SELECT petID, itemID FROM petOutfit").reduce(into: [:]) {
        guard let item = PetItem(rawValue: $1["itemID"]) else { return }
        $0[$1["petID"], default: []].insert(item)
      }
    }
  }

  /// ポイントを使っておやつをあげ、親密度を増やす。足りない・親密度が上限のときは何も書かない
  /// - Returns: あげたか
  @discardableResult
  public func feed(_ snack: PetSnack, petID: String) throws -> Bool {
    try database.writer.write { db in
      let points = try Int.fetchOne(db, sql: "SELECT points FROM petWallet") ?? 0
      var record = try Self.fetch(petID, in: db) ?? PetGrowthRecord()
      guard points >= snack.price, record.growth.bond < PetGrowth.maximumBond else { return false }
      try Self.spend(snack.price, in: db)
      record.growth.addBond(snack.bond)
      try Self.save(record, petID: petID, in: db)
      return true
    }
  }

  static func spend(_ points: Int, in db: Database) throws {
    try db.execute(sql: "UPDATE petWallet SET points = points - ?", arguments: [points])
  }

  static func itemProgress(in db: Database) throws -> PetItemProgress {
    let days = try Row.fetchAll(db, sql: "SELECT * FROM petDay")
    return PetItemProgress(
      points: try Int.fetchOne(db, sql: "SELECT points FROM petWallet") ?? 0,
      inputCount: days.reduce(0) { $0 + $1["inputCount"] },
      characterCount: days.reduce(0) { $0 + $1["characterCount"] },
      dayCount: days.count,
      longestStreak: PetStreak.longest(in: days.compactMap { UsageDate(index: $0["dayIndex"]) }),
      maximumBond: try Int.fetchOne(db, sql: "SELECT MAX(bond) FROM petGrowth") ?? 0,
      raisedPetCount: try Int.fetchOne(
        db, sql: "SELECT COUNT(*) FROM petGrowth WHERE inputCount > 0") ?? 0,
      achievementCount: try Int.fetchOne(
        db, sql: "SELECT COUNT(*) FROM petClaim WHERE period = 0") ?? 0,
      purchased: try Set(
        String.fetchAll(db, sql: "SELECT itemID FROM petItem").compactMap(PetItem.init(rawValue:))),
      purchasedFurniture: try Set(
        String.fetchAll(db, sql: "SELECT furnitureID FROM petFurniture")
          .compactMap(PetFurniture.init(rawValue:))))
  }
}
