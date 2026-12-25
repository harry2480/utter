import GRDB
import UtterCore

/// たまごの保存（PET-07）。かえったペットは育成の記録（`petGrowth`）ができるので、「出会った」ことを別には残さない
extension PetGrowthStore {
  /// たまごを手に入れられるかを決める値と、温めているたまご
  public func eggProgress() throws -> PetEggProgress {
    try database.writer.read { try Self.eggProgress(in: $0) }
  }

  /// たまごを1つ手に入れる。ポイントと交換するものは、その分を減らす。条件に届いていなければ何も書かない
  /// - Returns: 手に入れたか
  @discardableResult
  public func obtainEgg(_ kind: PetEggKind) throws -> Bool {
    try database.writer.write { db in
      guard try Self.eggProgress(in: db).canObtain(kind) else { return false }
      if case .points(let price) = kind.source {
        try db.execute(sql: "UPDATE petWallet SET points = points - ?", arguments: [price])
      }
      try db.execute(
        sql: "INSERT INTO petEgg (kind, inputCount) VALUES (?, 0)", arguments: [kind.rawValue])
      return true
    }
  }

  /// たまごをかえす。生まれたペットの育成の記録を作り、たまごを消す
  /// - Returns: 生まれたペットの識別子。まだかえらない・もうかえしたたまごなら `nil`
  public func hatchEgg(id: PetEgg.ID) throws -> String? {
    try database.writer.write { db in
      let progress = try Self.eggProgress(in: db)
      // 生まれるペットがいなければ、たまごを消さずに残す
      guard let egg = progress.eggs.first(where: { $0.id == id }), egg.canHatch,
        let petID = progress.nextPetID(from: egg.kind)
      else { return nil }
      try db.execute(sql: "DELETE FROM petEgg WHERE id = ?", arguments: [id])
      try Self.save(PetGrowthRecord(), petID: petID, in: db)
      return petID
    }
  }

  /// 育成の記録があるすべてのペット（図鑑）。読めない記録のペットは飛ばす
  public func records() throws -> [String: PetGrowthRecord] {
    try database.writer.read { db in
      let petIDs = try String.fetchAll(db, sql: "SELECT petID FROM petGrowth")
      return try petIDs.reduce(into: [:]) { records, petID in
        do {
          records[petID] = try Self.fetch(petID, in: db)
        } catch PetGrowthStoreError.corruptedRecord {}
      }
    }
  }

  private static func eggProgress(in db: Database) throws -> PetEggProgress {
    // 知らない種類のたまご（新しい版で足したもの）は出さず、消しもしない
    let eggs = try Row.fetchAll(db, sql: "SELECT * FROM petEgg ORDER BY id").compactMap { row in
      PetEggKind(rawValue: row["kind"]).map {
        PetEgg(id: row["id"], kind: $0, inputCount: row["inputCount"])
      }
    }
    return PetEggProgress(
      points: try Int.fetchOne(db, sql: "SELECT points FROM petWallet") ?? 0,
      dayCount: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM petDay") ?? 0,
      inputCount: try Int.fetchOne(db, sql: "SELECT SUM(inputCount) FROM petDay") ?? 0,
      metPetIDs: try Set(String.fetchAll(db, sql: "SELECT petID FROM petGrowth")), eggs: eggs)
  }
}
