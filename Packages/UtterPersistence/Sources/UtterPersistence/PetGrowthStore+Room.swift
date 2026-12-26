import GRDB
import UtterCore

/// 部屋の家具の保存（PET-10）。残すのは、交換した家具だけ。条件のある家具を使えるかは、毎回記録から決める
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
}
