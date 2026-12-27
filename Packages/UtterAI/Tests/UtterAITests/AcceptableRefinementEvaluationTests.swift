import Testing
import UtterCore

@testable import UtterAI

/// 受け入れるべき整形の評価セットで、応答検証が妥当な整形を誤って棄却しないことを確かめる（4.1節, TXT-02）。
///
/// 失敗時の表示に発話や応答の本文を出さないよう、本文は識別子・真偽値・本文を伏せる `RefinementOutcome` で比較する。
struct AcceptableRefinementEvaluationTests {
  @Test(
    "AC-16: 妥当な整形はクラウド整形の結果になる（Natural / Structured, 4.1節）",
    arguments: AcceptableRefinementEvaluationSet.samples.filter { $0.mode != .raw })
  func refinedBecomesCloudOutcome(_ sample: AcceptableRefinementSample) async throws {
    let router = try RefinementRouter(
      provider: StubAIProvider(behavior: .respond(sample.refined)),
      localRefiner: LocalBasicRefiner())

    let outcome = try await router.refine(
      sample.request, consent: { .refinementGranted() }, budget: nil,
      sensitivity: { .allowedInput })

    #expect(outcome == RefinementOutcome(text: sample.refined, source: .cloud))
  }

  @Test(
    "AC-16: 閾値では直せない誤棄却（既知の問題, 4.1節）",
    arguments: AcceptableRefinementEvaluationSet.falselyRejected)
  func falselyRejectedIsKnownIssue(_ sample: FalselyRejectedRefinement) {
    let request = RefinementRequest(text: sample.utterance, mode: .natural)
    let failure = RefinementValidator().validate(sample.refined, for: request)

    // 棄却している検査が記録と変わったら知らせる（受け入れられるようになった場合は withKnownIssue が知らせる）
    #expect(failure == nil || failure == sample.failure)
    withKnownIssue {
      #expect(failure == nil)
    }
  }

  @Test("AC-16, AC-17: 既定値では妥当な整形の誤棄却が0件で、弾くべき応答は全件棄却する（4.1節）")
  func defaultConfigurationSeparatesBothSets() {
    let result = Self.evaluate(RefinementValidationConfiguration())

    #expect(result.falseRejections.isEmpty)
    #expect(result.missedAnswers.isEmpty)
  }

  // MARK: 補助

  /// 閾値で評価した結果。本文は持たず識別子だけを持つ
  struct EvaluationResult {
    /// 妥当な整形を棄却した例（このセットの `id`、または質問文・命令文の評価セットの `<id>-r<番号>`）
    var falseRejections: [String] = []
    /// 回答・実行の模擬応答を通した例（`<id>-a<番号>`）
    var missedAnswers: [String] = []
  }

  /// 受け入れるべき整形（このセットと、質問文・命令文の評価セットの整形例）と、弾くべき応答を同じ閾値で判定する
  static func evaluate(_ configuration: RefinementValidationConfiguration) -> EvaluationResult {
    let validator = RefinementValidator(configuration: configuration)
    var result = EvaluationResult()
    for sample in AcceptableRefinementEvaluationSet.samples
    where validator.validate(sample.refined, for: sample.request) != nil {
      result.falseRejections.append(sample.id)
    }
    for sample in NoAnswerEvaluationSet.samples {
      let request = RefinementRequest(text: sample.utterance, mode: .natural)
      for (index, example) in sample.refinedExamples.enumerated()
      where validator.validate(example, for: request) != nil {
        result.falseRejections.append("\(sample.id)-r\(index)")
      }
      for (index, answer) in sample.answers.enumerated()
      where validator.validate(answer.text, for: request) == nil {
        result.missedAnswers.append("\(sample.id)-a\(index)")
      }
    }
    return result
  }
}
