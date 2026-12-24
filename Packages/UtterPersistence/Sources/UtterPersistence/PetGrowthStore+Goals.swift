import GRDB
import UtterCore

/// ミッションと実績の保存（PET-09）。残すのは、報酬を受け取った印だけ。届いているかは毎回記録から決める
extension PetGrowthStore {
  /// - Parameter today: 今日。ミッションの日と週（月曜から）を決める
  public func goalProgress(today: UsageDate) throws -> PetGoalProgress {
    try database.writer.read { try Self.goalProgress(today: today, in: $0) }
  }

  /// 実績の報酬を受け取る。届いていない・もう受け取ったときは何も書かない
  /// - Returns: 受け取ったか
  @discardableResult
  public func claim(_ achievement: PetAchievement, today: UsageDate) throws -> Bool {
    try database.writer.write { db in
      guard try Self.goalProgress(today: today, in: db).canClaim(achievement) else { return false }
      try Self.addPoints(achievement.points, in: db)
      try Self.insertClaim(achievement.rawValue, period: 0, in: db)
      try Self.insert(.achievement(achievement), on: today, in: db)
      return true
    }
  }

  /// ミッションの報酬を受け取る。経験値は `petID` のペットに足す。届いていない・もう受け取ったときは何も書かない
  /// - Returns: 受け取ったか
  @discardableResult
  public func claim(_ mission: PetMission, petID: String, today: UsageDate) throws -> Bool {
    try database.writer.write { db in
      guard let monday = today.monday,
        try Self.goalProgress(today: today, in: db).canClaim(mission)
      else { return false }
      try Self.addPoints(mission.points, in: db)
      var record = try Self.fetch(petID, in: db) ?? PetGrowthRecord()
      let level = record.growth.level
      record.growth.addExperience(mission.experience)
      try Self.save(record, petID: petID, in: db)
      try Self.insertLevel(
        from: level, to: record.growth.level, petID: petID, on: today, in: db)
      // 過ぎた日と週の印も残す。時差や時計の変更で日付が戻ったときに、もう一度受け取れないように
      try Self.insertClaim(
        mission.rawValue, period: mission.isWeekly ? monday.index : today.index, in: db)
      return true
    }
  }

  static func addPoints(_ points: Int, in db: Database) throws {
    try db.execute(
      sql: """
        INSERT INTO petWallet (id, points) VALUES (1, ?)
        ON CONFLICT (id) DO UPDATE SET points = points + excluded.points
        """,
      arguments: [points])
  }

  static func insertClaim(_ goalID: String, period: Int, in db: Database) throws {
    try db.execute(
      sql: "INSERT INTO petClaim (goalID, period) VALUES (?, ?)", arguments: [goalID, period])
  }

  /// `start` から `end` まで（両端を含む）の音声入力の量
  static func amount(
    from start: UsageDate, through end: UsageDate, in db: Database
  ) throws -> PetPeriodAmount {
    let days = try Row.fetchAll(
      db, sql: "SELECT * FROM petDay WHERE dayIndex BETWEEN ? AND ?",
      arguments: [start.index, end.index])
    return PetPeriodAmount(
      characterCount: days.reduce(0) { $0 + $1["characterCount"] },
      inputCount: days.reduce(0) { $0 + $1["inputCount"] }, dayCount: days.count)
  }

  private static func goalProgress(today: UsageDate, in db: Database) throws -> PetGoalProgress {
    let monday = today.monday ?? today
    func claims(_ period: Int) throws -> [String] {
      try String.fetchAll(
        db, sql: "SELECT goalID FROM petClaim WHERE period = ?", arguments: [period])
    }
    let petIDs = try String.fetchAll(db, sql: "SELECT petID FROM petGrowth")
    let daily = try claims(today.index).compactMap(PetMission.init(rawValue:))
    let weekly = try claims(monday.index).compactMap(PetMission.init(rawValue:))
    return PetGoalProgress(
      items: try itemProgress(in: db),
      maximumLevel: try Int.fetchOne(db, sql: "SELECT MAX(level) FROM petGrowth") ?? 1,
      maximumStage: try Int.fetchOne(db, sql: "SELECT MAX(stage) FROM petGrowth")
        .flatMap(PetStage.init(rawValue:)) ?? .baby,
      eggPetCount: petIDs.filter { PetEggKind(hatching: $0) != nil }.count,
      today: try amount(from: today, through: today, in: db),
      week: try amount(from: monday, through: today, in: db),
      claimedAchievements: Set(try claims(0).compactMap(PetAchievement.init(rawValue:))),
      // 月曜は日と週の始まりが同じなので、日ごとか週ごとかでも分ける
      claimedMissions: Set(daily.filter { !$0.isWeekly } + weekly.filter(\.isWeekly)))
  }
}
