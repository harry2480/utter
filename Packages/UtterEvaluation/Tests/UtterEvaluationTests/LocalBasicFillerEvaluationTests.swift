import Testing
import UtterText

@testable import UtterEvaluation

/// Local Basic（`BasicFormatter.natural`）のフィラー除去成功率と誤除去の件数（9章, TXT-02, #290）。
///
/// 成功率は `EvaluationReport` のフィラー除去成功率、誤除去は残すべき語を `terms` として数えた整形後の用語の誤り。
/// 結果は docs/精度評価.md の「Local Basic のフィラー除去の評価セット」に記録する。
struct LocalBasicFillerEvaluationTests {
  /// 規則で除けないと分かっている発話（迷う形は残す）。除けるようになったらテストが失敗して知らせる
  private static let knownFailures: Set<String> = ["FU13", "FC08"]
  /// 規則どおりに除くが、残すべき語だった発話（誤除去）。規則を変えたらここも見直す
  private static let knownFalseRemovals: Set<String> = ["FK24", "FK25", "FK26"]

  private static func evaluationSamples(
    _ samples: [LocalBasicFillerSample] = LocalBasicFillerEvaluationSet.samples
  ) -> [EvaluationSample] {
    let formatter = BasicFormatter(dictionaryTerms: LocalBasicFillerEvaluationSet.dictionaryTerms)
    return samples.map { sample in
      EvaluationSample(
        id: sample.id,
        category: sample.utterance.contains(where: \.isASCII) ? .mixedJapaneseEnglish : .japanese,
        reference: sample.utterance,
        terms: sample.keeps.isEmpty ? nil : sample.keeps,
        refinedOutput: formatter.natural(sample.utterance),
        fillers: sample.fillers.isEmpty ? nil : sample.fillers)
    }
  }

  @Test("9章: Local Basic のフィラー除去成功率は 95% 以上で、残すべき語を除かない")
  func successRateAndFalseRemovals() throws {
    let report = try EvaluationReport(samples: Self.evaluationSamples())

    let removals = report.overall.fillerRemovals
    #expect(removals.total == 47)
    #expect(removals.errors == Self.knownFailures.count)
    #expect(try #require(removals.accuracy) >= 0.95)
    // 誤除去（残すべき語が整形後に減った件数）
    #expect(
      report.overall.refinedTermErrors
        == ErrorCount(errors: Self.knownFalseRemovals.count, total: 32))
  }

  @Test("9章: 誤除去は既知のものだけ")
  func falseRemovalsAreKnown() {
    let falselyRemoved = Set(
      Self.evaluationSamples().filter { sample in
        TermAccuracy.count(
          terms: sample.terms ?? [], reference: sample.reference, hypothesis: sample.refinedOutput!
        ).errors > 0
      }.map(\.id))

    #expect(falselyRemoved == Self.knownFalseRemovals)
  }

  @Test("9章: フィラーが残る発話は既知のものだけ")
  func failuresAreKnown() {
    let samples = Self.evaluationSamples()
    let failed = Set(
      samples.filter { sample in
        let success = RefinementSuccess(fillers: sample.fillers ?? [], selfCorrections: [])
        return !(sample.fillers ?? []).isEmpty
          && !success.fillersRemoved(reference: sample.reference, refined: sample.refinedOutput!)
      }.map(\.id))

    #expect(failed == Self.knownFailures)
  }

  @Test("9章: 区分ごとの件数", arguments: LocalBasicFillerSample.Kind.allCases)
  func countsByKind(_ kind: LocalBasicFillerSample.Kind) throws {
    let samples = LocalBasicFillerEvaluationSet.samples.filter { $0.kind == kind }
    let report = try EvaluationReport(samples: Self.evaluationSamples(samples))
    let expected: [LocalBasicFillerSample.Kind: (total: Int, errors: Int)] = [
      .punctuated: (11, 0), .unpunctuated: (18, 1), .consecutive: (8, 1), .contextual: (10, 0),
      .keep: (0, 0),
    ]

    let removals = report.overall.fillerRemovals
    #expect(removals.total == expected[kind]?.total)
    #expect(removals.errors == expected[kind]?.errors)
    #expect(report.overall.refinedTermErrors.errors == (kind == .keep ? 3 : 0))
  }
}
