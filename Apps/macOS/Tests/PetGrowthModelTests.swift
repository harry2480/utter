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
    #expect(snapshot == PetGrowthModel.Snapshot())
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
    #expect(snapshot == PetGrowthModel.Snapshot())
    #expect(!model.removalFailed)
    #expect(try store.points() == 0)
  }

  @Test("PET-05: 記録を開けなければ、読めないことと消せなかったことを出す")
  func reportsUnavailableStore() async {
    let model = PetGrowthModel(
      settings: { AppSettings(petEnabled: true) }, openStore: { throw CancellationError() },
      calendar: Calendar(identifier: .gregorian))
    await model.removeAll()
    #expect(model.state == .unavailable)
    #expect(model.removalFailed)
    await model.reload()
    #expect(!model.removalFailed)
  }
}
