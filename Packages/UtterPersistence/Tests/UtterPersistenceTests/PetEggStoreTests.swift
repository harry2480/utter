import Foundation
import GRDB
import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットのたまごの保存")
struct PetEggStoreTests {
  private let database: UtterDatabase
  private let store: PetGrowthStore
  private let day: UsageDate

  init() throws {
    database = try UtterDatabase.inMemory()
    store = PetGrowthStore(database: database)
    day = try #require(UsageDate(year: 2026, month: 12, day: 24))
  }

  @Test("PET-07, PET-08: ポイントが足りるときだけ交換でき、その分だけ減る")
  func exchangesPoints() throws {
    #expect(try !store.obtainEgg(.forest))
    // 60 文字で 1 ポイント
    try store.recordInput(characterCount: 60 * 850, petID: "cat", on: day)
    #expect(try store.obtainEgg(.forest))
    #expect(try store.points() == 50)
    #expect(try !store.obtainEgg(.forest))
    #expect(try store.eggProgress().eggs.map(\.kind) == [.forest])
  }

  @Test("PET-07: 音声入力のたびに温まり、要る回数でかえって、まだ出会っていないペットが生まれる")
  func hatches() throws {
    try store.recordInput(characterCount: 60 * 1_600, petID: "cat", on: day)
    #expect(try store.obtainEgg(.forest))
    #expect(try store.obtainEgg(.forest))
    #expect(try !store.obtainEgg(.forest))
    let eggs = try store.eggProgress().eggs
    #expect(eggs.map(\.inputCount) == [0, 0])
    for _ in 1..<20 { try store.recordInput(characterCount: 1, petID: "cat", on: day) }
    #expect(try store.hatchEgg(id: eggs[0].id) == nil)
    try store.recordInput(characterCount: 1, petID: "cat", on: day)

    #expect(try store.hatchEgg(id: eggs[0].id) == "rabbit")
    #expect(try store.hatchEgg(id: eggs[0].id) == nil)
    #expect(try store.hatchEgg(id: eggs[1].id) == "fox")
    let records = try store.records()
    #expect(Set(records.keys) == ["cat", "rabbit", "fox"])
    #expect(records["fox"] == PetGrowthRecord())
    #expect(try store.eggProgress().eggs.isEmpty)
  }

  @Test("PET-07: 入力した日数と回数を、日ごとの記録から数える")
  func countsDaysAndInputs() throws {
    let next = try #require(UsageDate(year: 2026, month: 12, day: 25))
    for day in [day, day, next] { try store.recordInput(characterCount: 1, petID: "cat", on: day) }
    let progress = try store.eggProgress()
    #expect(progress.dayCount == 2)
    #expect(progress.inputCount == 3)
    #expect(progress.metPetIDs == ["cat"])
  }

  @Test("PET-07: 生まれるペットがいなければ、たまごを消さない")
  func keepsEggWithoutPet() throws {
    for petID in ["rabbit", "fox"] {
      try store.recordInput(characterCount: 1, petID: petID, on: day)
    }
    try database.writer.write {
      try $0.execute(sql: "INSERT INTO petEgg (id, kind, inputCount) VALUES (7, 'forest', 20)")
    }
    #expect(try store.hatchEgg(id: 7) == nil)
    #expect(try store.eggProgress().eggs.map(\.id) == [7])
  }

  @Test("PET-07: 読めない記録のペットだけを図鑑から除く")
  func skipsCorruptedRecord() throws {
    for petID in ["cat", "dog"] { try store.recordInput(characterCount: 1, petID: petID, on: day) }
    try database.writer.write {
      try $0.execute(sql: "UPDATE petGrowth SET stage = 99 WHERE petID = 'dog'")
    }
    #expect(try Set(store.records().keys) == ["cat"])
  }

  @Test("PET-07: 知らない種類のたまごは出さず、残しておく")
  func keepsUnknownEgg() throws {
    try database.writer.write {
      try $0.execute(sql: "INSERT INTO petEgg (kind, inputCount) VALUES ('future', 3)")
    }
    #expect(try store.eggProgress().eggs.isEmpty)
    #expect(
      try database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM petEgg") } == 1)
  }

  @Test("PET-05, PET-07: 育成の記録を消すと、たまごと出会ったペットも消える")
  func removesEggs() throws {
    try store.recordInput(characterCount: 60 * 800, petID: "cat", on: day)
    #expect(try store.obtainEgg(.forest))
    try store.removeAll()
    #expect(try store.eggProgress() == PetEggProgress())
    #expect(try store.records().isEmpty)
  }
}
