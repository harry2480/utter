import GRDB
import UtterCore

/// 日記の保存（PET-11）。残すのは、できごとの種類・対象の識別子・日だけ
extension PetGrowthStore {
  public func addEvent(_ event: PetEvent, on day: UsageDate) throws {
    try database.writer.write { try Self.insert(event, on: day, in: $0) }
  }

  /// `start` から `end` まで（両端を含む）の日記。新しい日から並べ、何もなかった日は出さない。
  /// 知らないできごと（新しい版で足したもの）は出さない
  public func diary(from start: UsageDate, through end: UsageDate) throws -> [PetDiaryDay] {
    let amounts = try days(from: start, through: end)
      .reduce(into: [Int: PetDay]()) { $0[$1.dayIndex] = $1 }
    let events = try database.writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM petEvent WHERE dayIndex BETWEEN ? AND ? ORDER BY id",
        arguments: [start.index, end.index]
      ).reduce(into: [Int: [PetEvent]]()) { events, row in
        guard let event = Self.event(row) else { return }
        events[row["dayIndex"], default: []].append(event)
      }
    }
    return Set(amounts.keys).union(events.keys).sorted(by: >).compactMap { index in
      UsageDate(index: index).map {
        PetDiaryDay(
          day: $0, characterCount: amounts[index]?.characterCount ?? 0,
          inputCount: amounts[index]?.inputCount ?? 0, events: events[index] ?? [])
      }
    }
  }

  static func insert(_ event: PetEvent, on day: UsageDate, in db: Database) throws {
    let (kind, subject, value): (String, String, Int?) =
      switch event {
      case .reachedLevel(let petID, let level): ("level", petID, level)
      case .evolved(let petID, let stage): ("evolved", petID, stage.rawValue)
      case .hatched(let petID): ("hatched", petID, nil)
      case .achievement(let achievement): ("achievement", achievement.rawValue, nil)
      case .item(let item): ("item", item.rawValue, nil)
      case .furniture(let furniture): ("furniture", furniture.rawValue, nil)
      case .season(.item(let item)): ("seasonItem", item.rawValue, nil)
      case .season(.furniture(let furniture)): ("seasonFurniture", furniture.rawValue, nil)
      case .season(.points(let points)): ("seasonPoints", "", points)
      }
    try db.execute(
      sql: "INSERT INTO petEvent (dayIndex, kind, subject, value) VALUES (?, ?, ?, ?)",
      arguments: [day.index, kind, subject, value])
  }

  /// レベルが区切りを越えていれば残す
  static func insertLevel(
    from old: Int, to new: Int, petID: String, on day: UsageDate, in db: Database
  ) throws {
    guard let level = PetEvent.milestone(from: old, to: new) else { return }
    try insert(.reachedLevel(petID: petID, level: level), on: day, in: db)
  }

  private static func event(_ row: Row) -> PetEvent? {
    let kind: String = row["kind"]
    let subject: String = row["subject"]
    let value: Int? = row["value"]
    return switch kind {
    case "level": value.map { .reachedLevel(petID: subject, level: $0) }
    case "evolved":
      value.flatMap(PetStage.init(rawValue:)).map { .evolved(petID: subject, stage: $0) }
    case "hatched": .hatched(petID: subject)
    case "achievement": PetAchievement(rawValue: subject).map { .achievement($0) }
    case "item": PetItem(rawValue: subject).map { .item($0) }
    case "furniture": PetFurniture(rawValue: subject).map { .furniture($0) }
    case "seasonItem": PetItem(rawValue: subject).map { .season(.item($0)) }
    case "seasonFurniture": PetFurniture(rawValue: subject).map { .season(.furniture($0)) }
    case "seasonPoints": value.map { .season(.points($0)) }
    default: nil
    }
  }
}
