import Foundation
import GRDB
import UtterCore

/// 1匹のペットの育成の記録（PET-05, PET-06）
public struct PetGrowthRecord: Hashable, Sendable {
  public var growth: PetGrowth
  /// これまでに入れた文字数
  public var characterCount: Int
  /// これまでに入れた回数
  public var inputCount: Int

  public init(growth: PetGrowth = PetGrowth(), characterCount: Int = 0, inputCount: Int = 0) {
    self.growth = growth
    self.characterCount = characterCount
    self.inputCount = inputCount
  }

  /// 今の累計で最終進化したときの姿
  public var finalForm: PetFinalForm {
    PetFinalForm(totalCharacters: characterCount, inputCount: inputCount)
  }
}

/// 1日の音声入力の量（PET-05）
public struct PetDay: Hashable, Sendable {
  /// 日（YYYYMMDD。`UsageDate.index`）
  public let dayIndex: Int
  public let characterCount: Int
  public let inputCount: Int
}

/// ペットの育成の記録の保存層（PET-05, PET-06, AC-28）。
///
/// ペットごとの育ち具合と累計・ポイント・日ごとの量だけを残す。本文・入力先のアプリやサイト・時刻は受け取らない。
/// 使用量の統計（`UsageEventStore`）とは別の表で、どちらを消してももう一方は変わらない
public struct PetGrowthStore: Sendable {
  private let database: UtterDatabase

  public init(database: UtterDatabase) {
    self.database = database
  }

  /// 音声入力1回分を足す。ペット・ポイント・日ごとの量を1つのトランザクションで書く
  /// - Parameters:
  ///   - characterCount: 入れた文字数。0 以下なら何も書かない
  ///   - petID: 選んでいるペット（組み込みの種類か自作のペットの識別子）
  ///   - day: 入れた日
  /// - Returns: 足した後の記録
  @discardableResult
  public func recordInput(characterCount: Int, petID: String, on day: UsageDate) throws
    -> PetGrowthRecord
  {
    guard characterCount > 0 else { return try record(for: petID) }
    let reward = PetInputReward(characterCount: characterCount)
    return try database.writer.write { db in
      var record = try Self.fetch(petID, in: db) ?? PetGrowthRecord()
      record.growth.addExperience(reward.experience)
      record.growth.addBond(1)
      record.characterCount += characterCount
      record.inputCount += 1
      try Self.save(record, petID: petID, in: db)
      try db.execute(
        sql: """
          INSERT INTO petWallet (id, points) VALUES (1, ?)
          ON CONFLICT (id) DO UPDATE SET points = points + excluded.points
          """,
        arguments: [reward.points])
      try db.execute(
        sql: """
          INSERT INTO petDay (dayIndex, characterCount, inputCount) VALUES (?, ?, 1)
          ON CONFLICT (dayIndex) DO UPDATE SET
            characterCount = characterCount + excluded.characterCount,
            inputCount = inputCount + 1
          """,
        arguments: [day.index, characterCount])
      return record
    }
  }

  /// ペットの記録。まだ育てていなければ生まれたばかりの記録
  public func record(for petID: String) throws -> PetGrowthRecord {
    try database.writer.read { try Self.fetch(petID, in: $0) } ?? PetGrowthRecord()
  }

  /// 次の段階へ進める（PET-06）。条件に届いていなければ何も書かず `nil`
  public func evolve(petID: String) throws -> PetGrowthRecord? {
    try database.writer.write { db in
      guard var record = try Self.fetch(petID, in: db),
        record.growth.evolve(finalForm: record.finalForm)
      else { return nil }
      try Self.save(record, petID: petID, in: db)
      return record
    }
  }

  /// ためたポイント
  public func points() throws -> Int {
    try database.writer.read { try Int.fetchOne($0, sql: "SELECT points FROM petWallet") } ?? 0
  }

  /// `start` から `end` まで（両端を含む）の、入力のあった日の量。古い順
  public func days(from start: UsageDate, through end: UsageDate) throws -> [PetDay] {
    try database.writer.read { db in
      try Row.fetchAll(
        db, sql: "SELECT * FROM petDay WHERE dayIndex BETWEEN ? AND ? ORDER BY dayIndex",
        arguments: [start.index, end.index]
      ).map {
        PetDay(
          dayIndex: $0["dayIndex"], characterCount: $0["characterCount"],
          inputCount: $0["inputCount"])
      }
    }
  }

  /// 育成の記録をすべて消す（「育成の記録を消す」）。使用量の統計・ペットの設定・自作の画像は消さない
  public func removeAll() throws {
    try database.writer.write { db in
      for table in ["petGrowth", "petWallet", "petDay"] {
        try db.execute(sql: "DELETE FROM \(table)")
      }
    }
  }

  // MARK: - 変換

  private static func fetch(_ petID: String, in db: Database) throws -> PetGrowthRecord? {
    guard
      let row = try Row.fetchOne(
        db, sql: "SELECT * FROM petGrowth WHERE petID = ?", arguments: [petID])
    else { return nil }
    guard let stage = PetStage(rawValue: row["stage"]) else {
      throw PetGrowthStoreError.corruptedRecord
    }
    var record = PetGrowthRecord(
      characterCount: row["characterCount"], inputCount: row["inputCount"])
    // 最終進化の姿が読めないときは、累計から決め直す
    let finalForm = (row["finalForm"] as String?).flatMap(PetFinalForm.init(rawValue:))
    record.growth = PetGrowth(
      level: row["level"], experience: row["experience"], bond: row["bond"], stage: stage,
      finalForm: finalForm ?? record.finalForm)
    return record
  }

  private static func save(_ record: PetGrowthRecord, petID: String, in db: Database) throws {
    let growth = record.growth
    try db.execute(
      sql: """
        INSERT OR REPLACE INTO petGrowth (
          petID, level, experience, bond, stage, finalForm, characterCount, inputCount
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """,
      arguments: [
        petID, growth.level, growth.experience, growth.bond, growth.stage.rawValue,
        growth.finalForm?.rawValue, record.characterCount, record.inputCount,
      ])
  }
}

public enum PetGrowthStoreError: Error, Hashable, Sendable {
  /// 保存した記録を読めない
  case corruptedRecord
}
