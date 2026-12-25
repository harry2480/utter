import Testing
import UtterCore
import UtterPersistence

@Suite("ペットの図鑑")
struct PetDexTests {
  private func entry(_ kind: PetKind, in dex: PetDex) throws -> PetDex.Entry {
    try #require(dex.entries.first { $0.kind == kind })
  }

  @Test("PET-07: 記録がないときは、最初から選べる種類だけに出会っていて、姿はまだ見ていない")
  func empty() throws {
    let dex = PetDex(records: [:])
    #expect(dex.entries.map(\.kind) == PetKind.allCases)
    #expect(dex.metCount == 10)
    #expect(dex.lookCount == 0)
    #expect(dex.totalLookCount == 64)
    #expect(try !entry(.kotodama, in: dex).isMet)
  }

  @Test("PET-06, PET-07: 育った段階までの姿を出し、見た目を戻していても減らない")
  func looks() throws {
    let growth = PetGrowth(level: 30, experience: 0, bond: 80, stage: .final, finalForm: .longTalk)
    let dex = PetDex(records: [
      PetKind.rabbit.rawValue: PetGrowthRecord(growth: growth, shownStage: .baby),
      PetKind.cat.rawValue: PetGrowthRecord(),
      "custom-1": PetGrowthRecord(),
    ])
    let rabbit = try entry(.rabbit, in: dex)
    #expect(rabbit.isMet)
    #expect(rabbit.looks.map(\.stage) == PetStage.allCases)
    #expect(rabbit.looks.last?.finalForm == .longTalk)
    #expect(try entry(.cat, in: dex).looks.map(\.stage) == [.baby])
    #expect(dex.metCount == 11)
    #expect(dex.lookCount == 5)
  }
}
