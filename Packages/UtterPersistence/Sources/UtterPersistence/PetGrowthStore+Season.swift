import GRDB
import UtterCore

/// 季節のイベントの保存（PET-11）。残すのは、年ごとに報酬を受け取った印と、受け取ったアイテム・家具だけ
extension PetGrowthStore {
  /// 今日開いているイベントの進み具合。開いていなければ `nil`
  public func seasonProgress(today: UsageDate) throws -> PetSeasonProgress? {
    try database.writer.read { try Self.seasonProgress(today: today, in: $0) }
  }

  /// 開いているイベントの報酬を受け取る。
  /// 開いているのが `season` でない・届いていない・今年の分をもう受け取ったときは何も書かない
  /// - Returns: 受け取った報酬
  @discardableResult
  public func claim(
    _ mission: PetSeasonMission, in season: PetSeason, today: UsageDate
  ) throws -> PetSeasonReward? {
    try database.writer.write { db in
      guard let progress = try Self.seasonProgress(today: today, in: db),
        progress.season == season, progress.canClaim(mission)
      else { return nil }
      let reward = progress.reward(for: mission)
      switch reward {
      case .item(let item):
        try db.execute(sql: "INSERT INTO petItem (itemID) VALUES (?)", arguments: [item.rawValue])
      case .furniture(let furniture):
        try db.execute(
          sql: "INSERT INTO petFurniture (furnitureID) VALUES (?)",
          arguments: [furniture.rawValue])
      case .points(let points): try Self.addPoints(points, in: db)
      }
      try Self.insertClaim(Self.claimID(mission, in: season), period: today.year, in: db)
      try Self.insert(.season(reward), on: today, in: db)
      return reward
    }
  }

  /// `petClaim` に残す識別子。`period` は年（ミッションは日付、実績は 0 なので重ならない）
  private static func claimID(_ mission: PetSeasonMission, in season: PetSeason) -> String {
    "season.\(season.rawValue).\(mission.rawValue)"
  }

  private static func seasonProgress(
    today: UsageDate, in db: Database
  ) throws -> PetSeasonProgress? {
    guard let season = PetSeason.current(on: today), let days = season.days(in: today.year) else {
      return nil
    }
    let claims = Set(
      try String.fetchAll(
        db, sql: "SELECT goalID FROM petClaim WHERE period = ?", arguments: [today.year]))
    return PetSeasonProgress(
      season: season, amount: try amount(from: days.lowerBound, through: today, in: db),
      claimed: Set(PetSeasonMission.allCases.filter { claims.contains(claimID($0, in: season)) }),
      items: try itemProgress(in: db))
  }
}
