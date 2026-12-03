import Foundation
import Testing
import UtterAI
import UtterEvaluation

@testable import CloudRefinementEval

@Suite("計画と上限の判定")
struct EvalPlanTests {
  private func options(
    maxCost: Decimal = 100, maxRequests: Int = 100, maxOutputTokens: Int = 100,
    text: EvalOptions.TextSource = .reference
  ) -> EvalOptions {
    EvalOptions(
      source: .file("set.json"), output: "/tmp/out.json", model: "model-x",
      inputPricePerMillionTokens: 1, outputPricePerMillionTokens: 5, maxCost: maxCost,
      maxRequests: maxRequests, maxOutputTokens: maxOutputTokens, text: text)
  }

  @Test("組み込みの評価セットは全件を送り、評価セットの辞書語を辞書語として渡す")
  func builtInSet() throws {
    let (samples, terms) = EvalPlan.builtIn(.localBasicFiller)
    let plan = try EvalPlan(samples: samples, dictionaryTerms: terms, options: options())

    #expect(samples.count > 0)
    #expect(Set(samples.map(\.id)).count == samples.count)
    #expect(plan.requestCount == samples.count)
    #expect(terms == ["えーと株式会社"])
    #expect(plan.items.allSatisfy { $0.request?.dictionaryTerms == terms })
    #expect(
      plan.items.allSatisfy { $0.request?.mode == .natural && $0.request?.style == .standard })
    #expect(plan.items.allSatisfy { $0.sample.refinedOutput == nil })
    // 評価セットとして utter-eval の検査を通る
    try EvaluationSample.validate(samples)
  }

  @Test("見込み費用はアプリと同じ式（指示文のバイト数 + 64、応答の最大トークン数）で、単価表から計算する")
  func expectedCost() throws {
    let plan = try EvalPlan(samples: sampleSet, dictionaryTerms: [], options: options())

    var expected = Decimal(0)
    for item in plan.items {
      let request = try #require(item.request)
      let prompt = try #require(RefinementPromptBuilder().build(request))
      let usage = try #require(item.expectedUsage)
      #expect(usage.inputTokens == prompt.system.utf8.count + prompt.user.utf8.count + 64)
      #expect(usage.outputTokens == 100)
      expected += Decimal(usage.inputTokens) / 1_000_000 + Decimal(500) / 1_000_000
    }
    #expect(try plan.maximumExpectedCost == expected)
  }

  @Test("件数が上限を超えたら送らない。上限ちょうどなら送る")
  func requestLimit() throws {
    let over = try EvalPlan(
      samples: sampleSet, dictionaryTerms: [], options: options(maxRequests: 2))
    let exact = try EvalPlan(
      samples: sampleSet, dictionaryTerms: [], options: options(maxRequests: 3))

    #expect(try over.limitViolation() == .tooManyRequests)
    #expect(try exact.limitViolation() == nil)
  }

  @Test("最大見込み費用が上限を超えたら送らない。上限ちょうどなら送る")
  func costLimit() throws {
    let total = try EvalPlan(samples: sampleSet, dictionaryTerms: [], options: options())
      .maximumExpectedCost
    let exact = try EvalPlan(
      samples: sampleSet, dictionaryTerms: [], options: options(maxCost: total))
    let under = try EvalPlan(
      samples: sampleSet, dictionaryTerms: [],
      options: options(maxCost: total - Decimal(string: "0.000001")!))

    #expect(try exact.limitViolation() == nil)
    #expect(try under.limitViolation() == .costLimitExceeded)
  }

  @Test("stt-output では sttOutput のない発話を送らず、件数と費用に数えない")
  func sttOutput() throws {
    let samples = [
      EvaluationSample(
        id: "A", category: .japanese, reference: "えーと明日です", sttOutput: "えーと明日です",
        fillers: ["えーと"]),
      EvaluationSample(id: "B", category: .japanese, reference: "明日です"),
    ]
    let plan = try EvalPlan(
      samples: samples, dictionaryTerms: [], options: options(text: .sttOutput))

    #expect(plan.requestCount == 1)
    #expect(plan.items[1].skipReason == .noSTTOutput)
    #expect(plan.items[1].expectedUsage == nil)
    #expect(
      try EvalPlan(samples: samples, dictionaryTerms: [], options: options(maxRequests: 1))
        .limitViolation() == .tooManyRequests)
    #expect(try plan.limitViolation() == nil)
  }

  @Test("評価セットの JSON から、整形結果と意味改変の判定を捨てて読む")
  func readsJSON() throws {
    let json = """
      [{"id":"A","category":"japanese","reference":"えーと明日です","fillers":["えーと"],
        "refinedOutput":"明日です","meaningChanges":[]}]
      """
    let samples = try EvalPlan.samples(fromJSON: Data(json.utf8))

    #expect(samples.count == 1)
    #expect(samples[0].refinedOutput == nil)
    #expect(samples[0].meaningChanges == nil)
    #expect(samples[0].fillers == ["えーと"])
  }

  @Test("読めない JSON・不備のある評価セットは拒否する")
  func rejectsInvalidJSON() {
    #expect(throws: EvalPlanError.invalidEvaluationSet) {
      try EvalPlan.samples(fromJSON: Data("{}".utf8))
    }
    let duplicated = """
      [{"id":"A","category":"japanese","reference":"明日です"},
       {"id":"A","category":"japanese","reference":"明後日です"}]
      """
    #expect(throws: EvalPlanError.invalidEvaluationSample(.duplicateID("A"))) {
      try EvalPlan.samples(fromJSON: Data(duplicated.utf8))
    }
  }

  @Test("単価が負・辞書語が空なら計画を作らない")
  func rejectsInvalidSettings() {
    var negative = options()
    negative.inputPricePerMillionTokens = -1
    #expect(throws: EvalPlanError.invalidPricing) {
      try EvalPlan(samples: sampleSet, dictionaryTerms: [], options: negative)
    }
    #expect(throws: EvalPlanError.invalidDictionaryTerm) {
      try EvalPlan(samples: sampleSet, dictionaryTerms: [""], options: options())
    }
  }
}
