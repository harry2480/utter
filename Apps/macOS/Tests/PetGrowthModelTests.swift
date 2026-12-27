import Foundation
import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの育成の記録と画面の値")
@MainActor
struct PetGrowthModelTests {
  private final class Settings {
    var value = AppSettings(petEnabled: true, petID: PetKind.dog.rawValue)
  }

  private let settings = Settings()
  private let store: PetGrowthStore
  private let model: PetGrowthModel

  init() throws {
    let store = PetGrowthStore(database: try UtterDatabase.inMemory())
    self.store = store
    model = PetGrowthModel(
      settings: { [settings] in settings.value }, openStore: { store },
      calendar: Calendar(identifier: .gregorian),
      now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  /// 記録のないときの画面の値
  private func emptySnapshot() throws -> PetGrowthModel.Snapshot {
    let today = try #require(
      UsageDate(
        Date(timeIntervalSince1970: 1_800_000_000), in: Calendar(identifier: .gregorian)))
    return PetGrowthModel.Snapshot(
      petID: PetKind.dog.rawValue, day: today,
      activity: PetActivity(records: [], today: today))
  }

  private var snapshot: PetGrowthModel.Snapshot? {
    if case .loaded(let snapshot) = model.state { snapshot } else { nil }
  }

  @Test("PET-05, AC-28: 音声入力のたびに、選んでいるペットの育ち具合・ポイント・今日の量が増える")
  func grows() async {
    model.recordInput(characterCount: 600)
    model.recordInput(characterCount: 60)
    await model.reload()
    #expect(snapshot?.record.growth.experience == 110)
    #expect(snapshot?.points == 11)
    #expect(snapshot?.todayCharacters == 660)
    #expect(snapshot?.todayInputs == 2)
    // 活動記録の今日の量にも入る（PET-11）
    #expect(snapshot?.activity?.days.last?.characterCount == 660)
    #expect(snapshot?.activity?.days.last?.inputCount == 2)

    // ペットを選び直すと、そのペットの育ち具合になる。ポイントと今日の量は共通
    settings.value.petID = PetKind.cat.rawValue
    await model.reload()
    #expect(snapshot?.record == PetGrowthRecord())
    #expect(snapshot?.points == 11)
  }

  @Test("PET-05, AC-28: ペットがオフの間は何も残さない")
  func ignoresInputWhileDisabled() async throws {
    settings.value.petEnabled = false
    model.recordInput(characterCount: 600)
    await model.reload()
    #expect(snapshot == (try emptySnapshot()))
  }

  @Test("PET-05: 入れ終えた時点で選んでいたペットに足す")
  func recordsForPetSelectedAtInput() async throws {
    model.recordInput(characterCount: 60)
    settings.value.petID = PetKind.cat.rawValue
    await model.reload()
    #expect(try store.record(for: PetKind.dog.rawValue).inputCount == 1)
    #expect(try store.record(for: PetKind.cat.rawValue).inputCount == 0)
  }

  @Test("PET-05, AC-28: 記録を消すと、先に頼んだ記録も含めて消える")
  func removesAll() async throws {
    model.recordInput(characterCount: 600)
    await model.removeAll()
    #expect(snapshot == (try emptySnapshot()))
    #expect(model.failure == nil)
    #expect(try store.points() == 0)
  }

  @Test("PET-07: たまごを交換してかえすと、生まれたペットが出て、一覧から選べるようになる")
  func hatchesEgg() async throws {
    #expect(!PetKind.selectable(metPetIDs: model.metPetIDs, selected: .dog).contains(.rabbit))
    model.recordInput(characterCount: 60 * 1_700)
    await model.obtainEgg(.sky)
    #expect(model.eggNotice == .obtained(.sky))
    await model.obtainEgg(.forest)
    #expect(model.eggNotice == nil)
    await model.removeAll()
    model.recordInput(characterCount: 60 * 1_700)
    await model.obtainEgg(.forest)
    #expect(snapshot?.points == 900)
    let egg = try #require(snapshot?.eggs.eggs.first)
    await model.hatch(egg)
    #expect(model.eggNotice == nil)

    for _ in 0..<20 { model.recordInput(characterCount: 1) }
    await model.hatch(egg)
    #expect(model.eggNotice == .hatched(PetKind.rabbit.rawValue))
    #expect(PetKind.selectable(metPetIDs: model.metPetIDs, selected: .dog).contains(.rabbit))
    await model.reload()
    #expect(model.eggNotice == nil)
  }

  @Test("PET-08: 交換したアイテムを付けると姿が変わり、外すと戻る")
  func wearsItem() async throws {
    model.recordInput(characterCount: 60 * 400)
    let petID = PetKind.dog.rawValue
    await model.setItem(.beret, isEquipped: true, petID: petID)
    #expect(snapshot?.outfit == [])
    await model.purchase(.beret)
    #expect(model.itemNotice == .purchased(.beret))
    #expect(snapshot?.points == 80)

    var changes = 0
    model.onLookChange = { changes += 1 }
    await model.setItem(.beret, isEquipped: true, petID: petID)
    #expect(model.look(for: petID)?.outfit == [.beret])
    #expect(changes == 1)
    await model.setItem(.beret, isEquipped: false, petID: petID)
    #expect(model.look(for: petID)?.outfit == [])
  }

  @Test("PET-08: おやつをあげると、ポイントを使って親密度が増える")
  func feedsSnack() async throws {
    model.recordInput(characterCount: 60 * 100)
    await model.reload()
    let bond = try #require(snapshot?.record.growth.bond)
    await model.feed(.fish, petID: PetKind.dog.rawValue)
    #expect(model.itemNotice == .fed(.fish, petID: PetKind.dog.rawValue, bond: bond + 7))
    #expect(snapshot?.record.growth.bond == bond + 7)
    #expect(snapshot?.points == 40)
    await model.feed(.fish, petID: PetKind.dog.rawValue)
    #expect(model.itemNotice == nil)
  }

  @Test("PET-08: おやつを続けて押し、2回目が足りずに断られても、1回目の結果を残す")
  func keepsNoticeOfFirstFeeding() async {
    let petID = PetKind.dog.rawValue
    model.recordInput(characterCount: 60 * 100)
    async let first: Void = model.feed(.fish, petID: petID)
    async let second: Void = model.feed(.fish, petID: petID)
    _ = await (first, second)
    #expect(snapshot?.points == 40)
    #expect(
      model.itemNotice
        == .fed(.fish, petID: petID, bond: snapshot?.record.growth.bond ?? 0))
  }

  @Test("PET-07: 最初から選べるペットと選んでいるペットは、出会っていなくても一覧に出る")
  func selectableKinds() {
    let kinds = PetKind.selectable(metPetIDs: [], selected: .owl)
    #expect(kinds.contains(.cat) && kinds.contains(.owl))
    #expect(!kinds.contains(.fox))
    // たまごから生まれるペットは、全部が組み込みの種類にある
    for petID in PetEggKind.allCases.flatMap(\.petIDs) {
      #expect(PetKind(rawValue: petID) != nil)
    }
  }

  @Test("PET-05, PET-09, PET-10: 記録を開けなければ、読めないことと、消せなかった・受け取れなかった・部屋を変えられなかったことを出す")
  func reportsUnavailableStore() async {
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { throw CancellationError() },
      calendar: Calendar(identifier: .gregorian))
    await model.removeAll()
    #expect(model.state == .unavailable)
    #expect(model.failure == .removal)
    await model.reload()
    await model.evolve(petID: PetKind.dog.rawValue, from: .baby)
    #expect(model.failure == .change)
    await model.reload()
    await model.claim(.firstInput)
    #expect(model.failure == .goal)
    #expect(model.goalNotice == nil)
    await model.reload()
    await model.setInRoom(true, petID: "cat")
    #expect(model.failure == .room)
    await model.reload()
    #expect(model.failure == nil)
  }

  @Test("PET-06: 条件に届いたら押したときに進化し、前の姿に戻してもレベルは変わらない")
  func evolves() async {
    // 経験値 220+240+260+280 でレベル5、親密度は1回ごとに1
    for _ in 0..<5 { model.recordInput(characterCount: 1200) }
    await model.evolve(petID: PetKind.dog.rawValue, from: .baby)
    #expect(snapshot?.record.growth.stage == .growing)
    #expect(
      model.evolution
        == PetGrowthModel.PetAndLook(
          petID: PetKind.dog.rawValue, look: PetLook(stage: .growing)))

    // 続けて押しても、次の条件に届くまで進まない
    await model.evolve(petID: PetKind.dog.rawValue, from: .growing)
    #expect(snapshot?.record.growth.stage == .growing)
    #expect(model.evolution == nil)

    let level = snapshot?.record.growth.level
    await model.show(.baby, petID: PetKind.dog.rawValue)
    #expect(model.look(for: PetKind.dog.rawValue) == PetLook(stage: .baby))
    #expect(snapshot?.record.growth.stage == .growing)
    #expect(snapshot?.record.growth.level == level)
  }

  @Test("PET-06: ペットを選び直しても、前のペットの記録で新しいペットの姿を描かず、進化もさせない")
  func keepsPetsApart() async throws {
    for _ in 0..<5 { model.recordInput(characterCount: 1200) }
    await model.evolve(petID: PetKind.dog.rawValue, from: .baby)
    #expect(model.look(for: PetKind.dog.rawValue) == PetLook(stage: .growing))
    // 読み直すまでは、選び直したペットの姿は分からない
    settings.value.petID = PetKind.cat.rawValue
    #expect(model.look(for: PetKind.cat.rawValue) == nil)
    await model.reload()
    #expect(model.look(for: PetKind.cat.rawValue) == PetLook(stage: .baby))
    #expect(model.evolution == nil)
    #expect(try store.record(for: PetKind.dog.rawValue).growth.stage == .growing)

    // 自作のペットは進化しないので、段階の姿を持たない
    let custom = CustomPetID().rawValue
    settings.value.petID = custom
    await model.reload()
    #expect(snapshot?.petID == custom)
    #expect(model.look(for: custom) == nil)
  }

  @Test("PET-06: 最終進化から前の段階に戻した姿は、最終進化の飾りを持たない")
  func lookOfEarlierStage() {
    let growth = PetGrowth(level: 30, experience: 0, bond: 80, stage: .final, finalForm: .longTalk)
    #expect(PetLook(record: PetGrowthRecord(growth: growth)).finalForm == .longTalk)
    #expect(PetLook(record: PetGrowthRecord(growth: growth, shownStage: .mature)).finalForm == nil)
  }

  @Test("PET-06: 姿が変わったときだけ知らせる（音声入力のたびには知らせない）")
  func notifiesLookChange() async {
    var count = 0
    model.onLookChange = { count += 1 }
    await model.reload()
    #expect(count == 1)
    for _ in 0..<5 { model.recordInput(characterCount: 1200) }
    await model.reload()
    #expect(count == 1)
    await model.evolve(petID: PetKind.dog.rawValue, from: .baby)
    #expect(count == 2)
    await model.show(.baby, petID: PetKind.dog.rawValue)
    #expect(count == 3)
    // 同じ段階の別のペットに選び直したときも知らせる
    settings.value.petID = PetKind.cat.rawValue
    await model.reload()
    #expect(count == 4)
  }
}
