import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの日記の保存")
struct PetDiaryStoreTests {
  private let database: UtterDatabase
  private let store: PetGrowthStore
  private let first: UsageDate
  private let second: UsageDate

  init() throws {
    database = try UtterDatabase.inMemory()
    store = PetGrowthStore(database: database)
    first = try #require(UsageDate(year: 2026, month: 12, day: 24))
    second = try #require(UsageDate(year: 2026, month: 12, day: 25))
  }

  @Test("PET-11: その日の量とできごとを、新しい日から並べる。何もない日は出さない")
  func listsDays() throws {
    try store.recordInput(characterCount: 60, petID: "cat", on: first)
    let events: [PetEvent] = [
      .hatched(petID: "owl"), .evolved(petID: "cat", stage: .growing), .item(.beret),
      .furniture(.chair), .reachedLevel(petID: "cat", level: 5),
    ]
    for event in events { try store.addEvent(event, on: second) }
    #expect(
      try store.diary(from: first, through: second) == [
        PetDiaryDay(day: second, characterCount: 0, inputCount: 0, events: events),
        PetDiaryDay(day: first, characterCount: 60, inputCount: 1, events: []),
      ])
    #expect(try store.diary(from: first, through: first).map(\.day) == [first])
  }

  @Test("PET-11: レベルは5ごとに、実績は受け取ったときに残す")
  func recordsMilestones() throws {
    // 1回で経験値 2,000。レベル1から4の合計は 200×4＋20×(1+2+3+4)＝1,000 なので、5 を越える
    try store.recordInput(characterCount: 12_000, petID: "cat", on: first)
    #expect(try store.claim(.firstInput, today: first))
    #expect(try !store.claim(.firstInput, today: first))
    let events = try #require(try store.diary(from: first, through: first).first?.events)
    #expect(events == [.reachedLevel(petID: "cat", level: 5), .achievement(.firstInput)])
    #expect(PetEvent.milestone(from: 5, to: 9) == nil)
    #expect(PetEvent.milestone(from: 4, to: 11) == 10)
  }

  @Test("PET-11: 知らないできごとは出さず、育成の記録を消すと日記も消える")
  func ignoresUnknownAndRemoves() throws {
    try database.writer.write {
      try $0.execute(
        sql: "INSERT INTO petEvent (dayIndex, kind, subject) VALUES (?, 'future', 'x')",
        arguments: [first.index])
    }
    #expect(try store.diary(from: first, through: second).isEmpty)
    try store.addEvent(.hatched(petID: "owl"), on: first)
    try store.removeAll()
    #expect(try store.diary(from: first, through: second).isEmpty)
  }
}
