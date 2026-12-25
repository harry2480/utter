import Testing
import UtterCore

@Suite("ペットの育成の計算")
struct PetGrowthTests {
  @Test(
    "PET-05: 音声入力1回の経験値とポイントは、入れた文字数だけで決まる",
    arguments: [
      (-1, 0, 0), (0, 0, 0), (1, 5, 1), (30, 5, 1), (33, 6, 1), (89, 15, 1), (90, 15, 2),
      (186, 31, 3), (600, 100, 10),
    ])
  func reward(characters: Int, experience: Int, points: Int) {
    let reward = PetInputReward(characterCount: characters)
    #expect(reward.experience == experience)
    #expect(reward.points == points)
  }

  @Test("PET-05: 経験値が届いた分だけレベルが上がり、余りは次に持ち越す")
  func levelUp() {
    var growth = PetGrowth()
    #expect(growth.experienceForNextLevel == 220)
    let result1 = growth.addExperience(219)
    #expect(result1 == 0)
    // 1→2 に 220、2→3 に 240
    let result2 = growth.addExperience(1 + 240 + 7)
    #expect(result2 == 2)
    #expect(growth.level == 3)
    #expect(growth.experience == 7)
    let result3 = growth.addExperience(-10)
    #expect(result3 == 0)
    #expect(growth.experience == 7)
  }

  @Test("PET-05: 親密度は上限で止まり、減らない")
  func bond() {
    var growth = PetGrowth()
    growth.addBond(-3)
    #expect(growth.bond == 5)
    growth.addBond(.max)
    #expect(growth.bond == PetGrowth.maximumBond)
  }

  @Test("PET-06: レベルと親密度の両方が届いたときだけ進化できる")
  func evolutionNeedsBoth() {
    #expect(!PetGrowth(level: 5, experience: 0, bond: 9, stage: .baby, finalForm: nil).canEvolve)
    #expect(!PetGrowth(level: 4, experience: 0, bond: 10, stage: .baby, finalForm: nil).canEvolve)
    var growth = PetGrowth(level: 5, experience: 0, bond: 10, stage: .baby, finalForm: nil)
    let result4 = growth.evolve(finalForm: .longTalk)
    #expect(result4)
    #expect(growth.stage == .growing)
    #expect(growth.finalForm == nil)
    let result5 = growth.evolve(finalForm: .longTalk)
    #expect(!result5)
    #expect(growth.stage == .growing)
  }

  @Test("PET-06: 最終進化の姿は1回の平均の長さで分かれ、その先はない")
  func finalForm() {
    #expect(PetFinalForm(totalCharacters: 1_300, inputCount: 10) == .longTalk)
    #expect(PetFinalForm(totalCharacters: 1_299, inputCount: 10) == .shortTalk)
    #expect(PetFinalForm(totalCharacters: 0, inputCount: 0) == .shortTalk)
    // 大きな合計でも丸めで境界を越えない
    let inputs = 100_000_000_000_000
    #expect(PetFinalForm(totalCharacters: 130 * inputs, inputCount: inputs) == .longTalk)
    #expect(PetFinalForm(totalCharacters: 130 * inputs - 1, inputCount: inputs) == .shortTalk)
    var growth = PetGrowth(level: 25, experience: 0, bond: 70, stage: .mature, finalForm: nil)
    let result6 = growth.evolve(finalForm: .longTalk)
    #expect(result6)
    #expect(growth.stage == .final)
    #expect(growth.finalForm == .longTalk)
    #expect(!growth.canEvolve)
  }

  @Test(
    "PET-06: 段階ごとに、レベルか親密度が1つでも足りなければ進化できない",
    arguments: [
      (PetStage.growing, 12, 40), (PetStage.mature, 25, 70),
    ])
  func evolutionThresholds(stage: PetStage, level: Int, bond: Int) {
    func growth(_ level: Int, _ bond: Int) -> PetGrowth {
      PetGrowth(level: level, experience: 0, bond: bond, stage: stage, finalForm: nil)
    }
    #expect(growth(level, bond).canEvolve)
    #expect(!growth(level - 1, bond).canEvolve)
    #expect(!growth(level, bond - 1).canEvolve)
  }

  @Test("PET-05: 保存した値から作り直しても変わらない")
  func roundTrip() {
    let growth = PetGrowth(
      level: 25, experience: 699, bond: 70, stage: .final, finalForm: .longTalk)
    #expect(growth.level == 25)
    #expect(growth.experience == 699)
    #expect(growth.bond == 70)
    #expect(growth.stage == .final)
    #expect(growth.finalForm == .longTalk)
  }

  @Test("PET-05: レベルが上限でも、足した後の値を保存して作り直せば変わらない")
  func roundTripAtMaximumLevel() {
    var growth = PetGrowth(
      level: .max, experience: .max - 1, bond: 5, stage: .baby, finalForm: nil)
    let gained = growth.addExperience(1)
    #expect(gained == 0)
    let restored = PetGrowth(
      level: growth.level, experience: growth.experience, bond: growth.bond, stage: growth.stage,
      finalForm: growth.finalForm)
    #expect(restored == growth)
  }

  @Test("PET-05: 壊れた保存値は範囲に収め、レベルは上げない")
  func restoresOutOfRangeValues() {
    let growth = PetGrowth(
      level: -2, experience: .max, bond: 900, stage: .baby, finalForm: .longTalk)
    #expect(growth.level == 1)
    #expect(growth.experience == 219)
    #expect(growth.bond == 100)
    #expect(growth.finalForm == nil)
  }
}
