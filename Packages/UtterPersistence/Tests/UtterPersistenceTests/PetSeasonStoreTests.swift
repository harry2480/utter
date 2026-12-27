import Testing
import UtterCore

@testable import UtterPersistence

@Suite("ペットの季節のイベントの保存")
struct PetSeasonStoreTests {
  private let store: PetGrowthStore

  init() throws {
    store = PetGrowthStore(database: try UtterDatabase.inMemory())
  }

  private func day(_ index: Int) throws -> UsageDate { try #require(UsageDate(index: index)) }

  private func record(_ count: Int, on index: Int) throws {
    for _ in 0..<count {
      try store.recordInput(characterCount: 10, petID: "cat", on: day(index))
    }
  }

  @Test("PET-11: 期間中の音声入力だけを数え、届いた報酬を1回だけ受け取れる")
  func claimsOnce() throws {
    try record(4, on: 2026_11_30)
    try record(4, on: 2026_12_01)
    let today = try day(2026_12_02)
    #expect(try store.claim(.inputs5, in: .christmas, today: today) == nil)
    try record(1, on: 2026_12_02)
    #expect(try store.claim(.inputs5, in: .halloween, today: today) == nil)
    #expect(try store.claim(.inputs5, in: .christmas, today: today) == .item(.santaHat))
    #expect(try store.claim(.inputs5, in: .christmas, today: today) == nil)
    let progress = try #require(try store.seasonProgress(today: today))
    #expect(progress.amount == PetPeriodAmount(characterCount: 50, inputCount: 5, dayCount: 2))
    #expect(progress.claimed == [.inputs5])
    #expect(try store.itemProgress().owns(PetItem.santaHat))
    #expect(
      try store.diary(from: today, through: today).first?.events == [.season(.item(.santaHat))])
  }

  @Test("PET-11: 日数のミッションとポイントの報酬も受け取れ、実績とほかのミッションの印と混ざらない")
  func claimsDaysAndPoints() throws {
    for index in [2027_02_07, 2027_02_08, 2027_02_09] { try record(5, on: index) }
    let today = try day(2027_02_09)
    let points = try store.itemProgress().points
    #expect(try store.claim(.days3, in: .valentine, today: today) == .points(300))
    #expect(try store.claim(.inputs15, in: .valentine, today: today) == .points(500))
    #expect(try store.itemProgress().points == points + 800)
    #expect(try store.itemProgress().achievementCount == 0)
    #expect(try store.goalProgress(today: today).claimedMissions.isEmpty)
    #expect(
      try store.diary(from: today, through: today).first?.events
        == [.season(.points(300)), .season(.points(500))])
  }

  @Test("PET-11: 期間が終わると受け取れない")
  func closes() throws {
    try record(5, on: 2026_12_25)
    #expect(try store.seasonProgress(today: day(2026_12_26)) == nil)
    #expect(try store.claim(.inputs5, in: .christmas, today: day(2026_12_26)) == nil)
  }

  @Test("PET-11: 次の年はやり直しになり、持っている家具の代わりにポイントを受け取る")
  func repeatsNextYear() throws {
    try record(5, on: 2027_01_02)
    #expect(
      try store.claim(.inputs5, in: .newYear, today: day(2027_01_02)) == .furniture(.kadomatsu))
    #expect(try store.itemProgress().owns(PetFurniture.kadomatsu))
    try record(5, on: 2028_01_02)
    let points = try store.itemProgress().points
    #expect(
      try store.claim(.inputs5, in: .newYear, today: day(2028_01_02))
        == .points(PetSeasonReward.duplicatePoints))
    #expect(try store.itemProgress().points == points + PetSeasonReward.duplicatePoints)
  }

  @Test("PET-11: 「育成の記録を消す」で、受け取った印とアイテムも消える")
  func removesAll() throws {
    try record(5, on: 2026_12_01)
    try store.claim(.inputs5, in: .christmas, today: day(2026_12_01))
    try store.removeAll()
    #expect(
      try store.seasonProgress(today: day(2026_12_01)) == PetSeasonProgress(season: .christmas))
  }
}
