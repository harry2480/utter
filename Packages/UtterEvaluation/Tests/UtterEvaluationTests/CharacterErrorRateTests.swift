import Testing

@testable import UtterEvaluation

struct CharacterErrorRateTests {
  @Test("AC-04: 正規化してから文字誤りを数える")
  func countsAfterNormalization() {
    let count = CharacterErrorRate().count(reference: "明日、三時に集合。", hypothesis: "明日 3時に集合")

    #expect(count == ErrorCount(errors: 0, total: 7))
    #expect(count.errorRate == 0)
  }

  @Test("AC-04: 分母は正規化後の正解の文字数")
  func denominatorIsNormalizedReferenceLength() {
    let count = CharacterErrorRate().count(reference: "今日は、晴れ。", hypothesis: "今日は雨")

    #expect(count == ErrorCount(errors: 2, total: 5))
    #expect(count.errorRate == 0.4)
  }
}
