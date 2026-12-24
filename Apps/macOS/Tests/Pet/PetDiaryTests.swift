import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの日記に残すできごと")
@MainActor
struct PetDiaryTests {
  @Test("PET-11: 進化・ふ化・交換を日記に残し、できなかった操作は残さない")
  func recordsEvents() async throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let calendar = Calendar(identifier: .gregorian)
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    let day = try #require(UsageDate(now, in: calendar))
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true, petID: "dog") }, openStore: { store },
      calendar: calendar, now: { now })
    // まだできない操作
    await model.evolve(petID: "dog", from: .baby)
    await model.purchase(.beret)
    await model.purchase(.chair)
    #expect(try store.diary(from: day, through: day).isEmpty)

    for _ in 0..<25 { model.recordInput(characterCount: 60 * 80) }
    await model.evolve(petID: "dog", from: .baby)
    await model.purchase(.beret)
    await model.purchase(.chair)
    await model.obtainEgg(.forest)
    for _ in 0..<20 { model.recordInput(characterCount: 1) }
    let egg = try #require(try store.eggProgress().eggs.first)
    await model.hatch(egg)
    let events = try #require(try store.diary(from: day, through: day).first?.events)
    let expected: [PetEvent] = [
      .evolved(petID: "dog", stage: .growing), .item(.beret), .furniture(.chair),
      .hatched(petID: "rabbit"),
    ]
    let others = events.filter { if case .reachedLevel = $0 { false } else { true } }
    #expect(others == expected)

    // 記録を消すと日記も消え、模様替えの途中なら終える
    model.roomEditor = PetRoomEditor(room: .initial)
    await model.removeAll()
    #expect(try store.diary(from: day, through: day).isEmpty)
    #expect(model.roomEditor == nil)
  }
}
