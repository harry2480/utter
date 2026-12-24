import Testing

@testable import UtterCore

@Suite("ペットのたまご")
struct PetEggTests {
  @Test("PET-07: 1匹のペットは1種類のたまごからだけ生まれる")
  func petsHaveOneEgg() {
    let petIDs = PetEggKind.allCases.flatMap(\.petIDs)
    #expect(Set(petIDs).count == petIDs.count)
    #expect(PetEggKind(hatching: "owl") == .sky)
    #expect(PetEggKind(hatching: "cat") == nil)
  }

  @Test("PET-07: 要る回数に届いたたまごだけがかえる")
  func hatchesAtRequiredInputs() {
    #expect(!PetEgg(id: 1, kind: .forest, inputCount: 19).canHatch)
    #expect(PetEgg(id: 1, kind: .forest, inputCount: 20).canHatch)
    #expect(PetEgg(id: 1, kind: .forest, inputCount: 500).inputCount == 20)
    #expect(!PetEgg(id: 1, kind: .word, inputCount: 99).canHatch)
  }

  @Test("PET-07, PET-08: ポイント・日数・回数が届いたときだけ手に入る")
  func obtainable() {
    #expect(!PetEggProgress(points: 799).canObtain(.forest))
    #expect(PetEggProgress(points: 800).canObtain(.forest))
    #expect(!PetEggProgress(points: 800).canObtain(.sky))
    #expect(!PetEggProgress(points: 9_999, dayCount: 89).canObtain(.celebration))
    #expect(PetEggProgress(dayCount: 90).canObtain(.celebration))
    #expect(!PetEggProgress(points: 9_999, inputCount: 1_999).canObtain(.word))
    #expect(PetEggProgress(inputCount: 2_000).canObtain(.word))
  }

  @Test("PET-07: まだ出会っていないペットの数より多くは手に入らない")
  func remaining() {
    var progress = PetEggProgress(points: 9_999)
    #expect(progress.nextPetID(from: .forest) == "rabbit")
    progress.metPetIDs = ["rabbit"]
    #expect(progress.nextPetID(from: .forest) == "fox")
    #expect(progress.canObtain(.forest))
    progress.eggs = [PetEgg(id: 1, kind: .forest, inputCount: 0)]
    #expect(!progress.canObtain(.forest))
    progress.eggs = []
    progress.metPetIDs = ["rabbit", "fox"]
    #expect(progress.nextPetID(from: .forest) == nil)
    #expect(!progress.canObtain(.forest))
  }
}
