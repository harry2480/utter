import Foundation
import Synchronization
import Testing
import UtterCore
import UtterPersistence

@Suite("ペット画面の部屋")
@MainActor
struct PetRoomTests {
  @Test("PET-10: 何匹いても部屋の中に収まり、1つの家具は1匹だけが使う", arguments: PetRoomTime.allCases)
  func spotsStayInside(time: PetRoomTime) {
    let half = PetRoomSpot.petSize / 2
    for count in 0...20 {
      for turn in 0..<8 {
        let spots = PetRoomSpot.spots(count: count, in: .initial, time: time, turn: turn)
        #expect(spots.count == count)
        #expect(
          spots.allSatisfy {
            (half...PetRoom.width - half).contains($0.x) && $0.y >= half
              && $0.y + half <= PetRoom.height
          })
        let used = spots.compactMap(\.activity.furniture)
        #expect(Set(used).count == used.count)
        // 散歩しているペットどうしも、同じ場所に重ならない
        #expect(Set(spots.prefix(8).map { [$0.x, $0.y] }).count == min(count, 8))
      }
    }
  }

  @Test("PET-10: 夜に2匹以上いれば、だれかがベッドで眠る。家具をしまうと、その過ごし方はしない")
  func activitiesFollowFurniture() {
    for turn in 0..<6 {
      let night = PetRoomSpot.spots(count: 2, in: .initial, time: .night, turn: turn)
      #expect(night.contains { $0.activity == .sleep })
      let empty = PetRoomSpot.spots(count: 3, in: PetRoom(), time: .night, turn: turn)
      #expect(empty.allSatisfy { $0.activity == .stroll })
    }
    // 1匹だけでも、どの時間帯でも過ごし方を変えられる
    for time in PetRoomTime.allCases {
      let activities = (0..<6).flatMap {
        PetRoomSpot.spots(count: 1, in: .initial, time: time, turn: $0).map(\.activity)
      }
      #expect(Set(activities).count == 6)
    }
  }

  @Test("PET-10: 時刻から時間帯を決める")
  func timeOfDay() {
    #expect([5, 15].map(PetRoomTime.init(hour:)) == [.day, .day])
    #expect([16, 18].map(PetRoomTime.init(hour:)) == [.evening, .evening])
    #expect([19, 0, 4].map(PetRoomTime.init(hour:)) == [.night, .night, .night])
  }

  @Test("PET-10: 部屋には、育てたペットと選んでいるペットを入れられる。消した自作のペットは出さない")
  func residents() async throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let day = try #require(UsageDate(year: 2026, month: 12, day: 25))
    let custom = CustomPetID()
    try store.recordInput(characterCount: 60, petID: "cat", on: day)
    try store.equip(.strawHat, petID: "cat")
    try store.recordInput(characterCount: 60, petID: custom.rawValue, on: day)
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true, petID: "dog") }, openStore: { store },
      calendar: Calendar(identifier: .gregorian))
    await model.setInRoom(true, petID: "cat")
    guard case .loaded(let snapshot) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(snapshot.room == .initial)
    #expect(snapshot.roomPetIDs == ["cat"])
    let all = snapshot.roomCandidates(customPets: [custom]) { _ in "じぶん" }
    #expect(all.map(\.name) == ["ねこ", "いぬ", "じぶん"])
    // 部屋では、そのペットの着せ替えのまま過ごす
    #expect(all.first?.look?.outfit == [.strawHat])
    #expect(all.last?.look == nil)
    #expect(snapshot.roomCandidates(customPets: []) { _ in "" }.map(\.id) == ["cat", "dog"])

    await model.setInRoom(false, petID: "cat")
    guard case .loaded(let emptied) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(emptied.roomPetIDs.isEmpty)
  }

  @Test("PET-10: まだ育てていないペットも、部屋に入れたら選び直しても残る。記録を消すと部屋も最初に戻る")
  func keepsResidentWithoutRecord() async throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    try store.equip(.strawHat, petID: "cat")
    // 部屋に入れたあとで「いぬ」に選び直した状態
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true, petID: "dog") }, openStore: { store },
      calendar: Calendar(identifier: .gregorian))
    await model.setInRoom(true, petID: "cat")
    guard case .loaded(let snapshot) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    let candidates = snapshot.roomCandidates(customPets: []) { _ in "" }
    #expect(candidates.map(\.id) == ["cat", "dog"])
    #expect(candidates.first?.look?.outfit == [.strawHat])

    try store.removeAll()
    await model.reload()
    guard case .loaded(let cleared) = model.state else {
      Issue.record("記録を読めない")
      return
    }
    #expect(cleared.roomPetIDs.isEmpty)
    #expect(cleared.room == .initial)
  }

  @Test("PET-10: 保存を開けないときは、部屋を変えられなかったと知らせる")
  func reportsFailure() async {
    struct Unavailable: Error {}
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { throw Unavailable() },
      calendar: Calendar(identifier: .gregorian))
    await model.setInRoom(true, petID: "cat")
    #expect(model.failure == .room)
  }

  @Test("PET-10: 続けて押した1回目だけが失敗しても、2回目が済めば失敗の知らせを残さない")
  func clearsFailureAfterSuccess() async throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    let opened = Mutex(0)
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) },
      openStore: {
        if opened.withLock({
          $0 += 1
          return $0
        }) == 1 {
          throw CancellationError()
        }
        return store
      }, calendar: Calendar(identifier: .gregorian))
    async let first: Void = model.setInRoom(true, petID: "cat")
    async let second: Void = model.setInRoom(true, petID: "dog")
    _ = await (first, second)
    #expect(model.failure == nil)
    #expect(try store.roomPetIDs().count == 1)
  }
}
