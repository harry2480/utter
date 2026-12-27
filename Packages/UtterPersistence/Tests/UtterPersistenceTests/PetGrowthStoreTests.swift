import Foundation
import GRDB
import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの育成の記録の保存")
struct PetGrowthStoreTests {
  private let database: UtterDatabase
  private let store: PetGrowthStore
  private let day: UsageDate

  init() throws {
    database = try UtterDatabase.inMemory()
    store = PetGrowthStore(database: database)
    day = try #require(UsageDate(year: 2026, month: 12, day: 24))
  }

  @Test("PET-05, AC-28: 入れるたびに、選んでいるペットの育ち具合・ポイント・日ごとの量が増える")
  func recordsInput() throws {
    #expect(try store.record(for: "cat") == PetGrowthRecord())
    try store.recordInput(characterCount: 600, petID: "cat", on: day)
    let returned = try store.recordInput(characterCount: 30, petID: "cat", on: day)
    try store.recordInput(characterCount: 60, petID: "dog", on: day)

    let cat = try store.record(for: "cat")
    #expect(cat == returned)
    #expect(cat.growth.experience == 105)
    #expect(cat.growth.bond == 7)
    #expect(cat.characterCount == 630)
    #expect(cat.inputCount == 2)
    #expect(try store.record(for: "dog").growth.experience == 10)
    #expect(try store.points() == 12)
    #expect(
      try store.days(from: day, through: day)
        == [PetDay(dayIndex: 20_261_224, characterCount: 690, inputCount: 3)])
  }

  @Test("PET-05: 文字がなければ何も残さない", arguments: [0, -1])
  func ignoresEmptyInput(characterCount: Int) throws {
    try store.recordInput(characterCount: characterCount, petID: "cat", on: day)
    #expect(try store.record(for: "cat") == PetGrowthRecord())
    #expect(try store.points() == 0)
    #expect(try store.days(from: day, through: day).isEmpty)
  }

  @Test("PET-06: 条件に届いたときだけ進化を保存し、最終進化の姿は累計で決める")
  func evolves() throws {
    #expect(try store.evolve(petID: "cat", from: .baby) == nil)
    try insert(level: 25, bond: 69, stage: 3, finalForm: nil, characters: 1_000, inputs: 5)
    #expect(try store.evolve(petID: "cat", from: .mature) == nil)
    try store.recordInput(characterCount: 6, petID: "cat", on: day)

    let evolved = try #require(try store.evolve(petID: "cat", from: .mature))
    #expect(evolved.growth.stage == .final)
    #expect(evolved.growth.finalForm == .longTalk)
    #expect(try store.record(for: "cat") == evolved)
  }

  @Test("PET-06: 続けて押しても2段階は進まない")
  func evolvesOneStageAtATime() throws {
    try insert(level: 30, bond: 80, stage: 1, finalForm: nil, characters: 1_000, inputs: 5)
    #expect(try store.evolve(petID: "cat", from: .baby)?.growth.stage == .growing)
    #expect(try store.evolve(petID: "cat", from: .baby) == nil)
    #expect(try store.record(for: "cat").growth.stage == .growing)
  }

  @Test("PET-06: 見た目を前の段階に戻しても育ち具合は変わらず、進化すると新しい段階の見た目になる")
  func showsEarlierStage() throws {
    try insert(level: 30, bond: 80, stage: 2, finalForm: nil, characters: 1_000, inputs: 5)
    let before = try store.record(for: "cat")
    #expect(before.shownStage == .growing)
    #expect(try store.show(.final, petID: "cat").shownStage == .growing)
    try store.show(.baby, petID: "cat")
    #expect(try store.record(for: "cat").shownStage == .baby)
    #expect(try store.record(for: "cat").growth == before.growth)
    // 話しても見た目の選択は変わらない
    try store.recordInput(characterCount: 6, petID: "cat", on: day)
    #expect(try store.record(for: "cat").shownStage == .baby)
    #expect(try store.evolve(petID: "cat", from: .growing)?.shownStage == .mature)
  }

  @Test("PET-05: 途中で書けなければ、育ち具合もポイントも増やさない")
  func rollsBackPartialWrites() throws {
    try store.recordInput(characterCount: 60, petID: "cat", on: day)
    let before = try store.record(for: "cat")
    try database.writer.write { try $0.execute(sql: "DROP TABLE petDay") }
    #expect(throws: (any Error).self) {
      try store.recordInput(characterCount: 60, petID: "cat", on: day)
    }
    #expect(try store.record(for: "cat") == before)
    #expect(try store.points() == 1)
  }

  @Test("PET-05: 日ごとの量は、両端の日を含めて古い順に返す")
  func daysInRange() throws {
    let days = try [22, 23, 24, 25].map { try #require(UsageDate(year: 2026, month: 12, day: $0)) }
    for day in days.reversed() {
      try store.recordInput(characterCount: day.day, petID: "cat", on: day)
    }
    #expect(
      try store.days(from: days[1], through: days[2]).map(\.dayIndex) == [20_261_223, 20_261_224])
  }

  @Test("PET-06: 最終進化の姿が読めないときは累計から決め直す")
  func recoversUnknownFinalForm() throws {
    try insert(level: 30, bond: 80, stage: 4, finalForm: "?", characters: 1_000, inputs: 5)
    #expect(try store.record(for: "cat").growth.finalForm == .longTalk)
  }

  @Test("PET-05: 読めない段階の記録は、生まれたばかりに戻さずエラーにする")
  func rejectsUnknownStage() throws {
    try insert(level: 30, bond: 80, stage: 9, finalForm: nil, characters: 1_000, inputs: 5)
    #expect(throws: PetGrowthStoreError.corruptedRecord) {
      try store.recordInput(characterCount: 60, petID: "cat", on: day)
    }
    #expect(try store.points() == 0)
  }

  @Test("PET-05, AC-28: 育成の記録を消しても使用量の統計は残り、統計を消しても育成の記録は残る")
  func removalIsIndependentOfStatistics() throws {
    let usage = UsageEventStore(database: database)
    let calendar = Calendar(identifier: .gregorian)
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    let month = try UsageMonth(year: 2026, month: 9)
    try usage.record(
      UsageEvent(occurredAt: date, purpose: .dictation, outcome: .succeeded, characterCount: 60),
      calendar: calendar)
    try store.recordInput(characterCount: 60, petID: "cat", on: day)

    try store.removeAll()
    #expect(try store.record(for: "cat") == PetGrowthRecord())
    #expect(try store.points() == 0)
    #expect(try store.days(from: day, through: day).isEmpty)
    #expect(try usage.records(from: month, through: month).count == 1)

    try store.recordInput(characterCount: 60, petID: "cat", on: day)
    try usage.removeAll()
    #expect(try store.points() == 1)
  }

  @Test("PET-05, PET-07〜11, AC-28: 育成の記録を消すと、たまご・アイテム・家具・部屋・受け取った印・出来事もすべて消える")
  func removesEveryPetTable() throws {
    for _ in 0..<5 { try store.recordInput(characterCount: 60 * 1_000, petID: "cat", on: day) }
    #expect(try store.obtainEgg(.forest))
    #expect(try store.purchase(.beret))
    #expect(try store.equip(.beret, petID: "cat"))
    #expect(try store.purchase(.chair))
    #expect(try store.save(.initial))
    try store.setInRoom(true, petID: "cat")
    #expect(try store.claim(.firstInput, today: day))
    #expect(try store.claim(.inputs5, in: .christmas, today: day) == .item(.santaHat))
    // 表を足したときに消し忘れないよう、表の一覧はデータベースから読む
    let before = try petTableCounts()
    #expect(!before.isEmpty)
    #expect(before.filter { $0.value == 0 }.isEmpty)

    try store.removeAll()
    #expect(try petTableCounts().filter { $0.value > 0 }.isEmpty)
    #expect(try store.room() == .initial)
  }

  /// ペットの表の名前と行の数
  private func petTableCounts() throws -> [String: Int] {
    try database.writer.read { db in
      let names = try String.fetchAll(
        db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'pet%'")
      return try names.reduce(into: [:]) {
        $0[$1] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($1)")
      }
    }
  }

  private func insert(
    level: Int, bond: Int, stage: Int, finalForm: String?, characters: Int, inputs: Int
  ) throws {
    try database.writer.write { db in
      try db.execute(
        sql: "INSERT INTO petGrowth VALUES ('cat', ?, 0, ?, ?, ?, NULL, ?, ?)",
        arguments: [level, bond, stage, finalForm, characters, inputs])
    }
  }
}
