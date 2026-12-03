import Foundation
import UtterAI
import UtterCore
import UtterEvaluation
import UtterEvaluationSets
import UtterText

/// 評価セットと、整形に送る入力（`RefinementRequest`）・見込み費用・上限の判定。ネットワークには出ない。
public struct EvalPlan: Sendable {
  public struct Item: Sendable {
    public let sample: EvaluationSample
    /// 送る入力。送らない発話は `nil`（`skipReason` に理由）
    public let request: RefinementRequest?
    public let skipReason: NotSentReason?
    /// 送る前に予約する見込みのトークン使用量（入力の見込み + 応答の最大トークン数）
    public let expectedUsage: TokenUsage?
  }

  public let items: [Item]
  public let model: String
  public let priceTable: PriceTable
  public let maxCost: Decimal
  public let maxRequests: Int

  /// 送る件数
  public var requestCount: Int { items.filter { $0.request != nil }.count }

  /// 送る発話すべての最大見込み費用の合計（応答が最大トークン数まで返った場合）
  public var maximumExpectedCost: Decimal {
    get throws(EvalPlanError) {
      let estimator = CostEstimator(priceTable: priceTable)
      var total = Decimal(0)
      for usage in items.compactMap(\.expectedUsage) {
        do throws(CostEstimationError) {
          total += try estimator.estimate(model: model, usage: usage).amount
        } catch {
          throw .cannotEstimate
        }
      }
      return total
    }
  }

  /// 上限に収まらなければ送らない理由を返す。収まれば `nil`
  public func limitViolation() throws(EvalPlanError) -> LimitViolation? {
    if requestCount > maxRequests {
      return .tooManyRequests
    }
    if try maximumExpectedCost > maxCost {
      return .costLimitExceeded
    }
    return nil
  }

  public enum LimitViolation: Hashable, Sendable {
    case tooManyRequests
    case costLimitExceeded
  }

  /// 評価セットから計画を作る。
  ///
  /// 入力はアプリと同じ `RefinementRequestPreparer`（辞書の置換・話した記号の名前の変換・辞書語）で組み立てる。
  public init(
    samples: [EvaluationSample],
    dictionaryTerms: [String],
    options: EvalOptions
  ) throws(EvalPlanError) {
    let currency: CostCurrency
    let priceTable: PriceTable
    do throws(PricingError) {
      currency = try CostCurrency(code: options.currency)
      priceTable = try PriceTable(
        currency: currency, updatedOn: try Self.today(),
        prices: [
          try ModelPrice(
            model: options.model,
            inputPerMillionTokens: options.inputPricePerMillionTokens,
            outputPerMillionTokens: options.outputPricePerMillionTokens)
        ])
    } catch {
      throw .invalidPricing
    }
    var terms: [DictionaryTerm] = []
    let dictionary: UserDictionary
    do throws(UserDictionaryError) {
      for term in dictionaryTerms {
        terms.append(try DictionaryTerm(term))
      }
      dictionary = try UserDictionary(terms: terms)
    } catch {
      throw .invalidDictionaryTerm
    }
    let preparer = RefinementRequestPreparer(dictionary: dictionary)

    items = samples.map { sample in
      let text: String?
      switch options.text {
      case .reference: text = sample.reference
      case .sttOutput: text = sample.sttOutput
      }
      guard let text, !text.isEmpty else {
        return Item(sample: sample, request: nil, skipReason: .noSTTOutput, expectedUsage: nil)
      }
      let request = preparer.prepare(transcript: text, mode: options.mode, style: options.style)
      return Item(
        sample: sample, request: request, skipReason: nil,
        expectedUsage: Self.expectedUsage(for: request, maxOutputTokens: options.maxOutputTokens))
    }
    self.model = options.model
    self.priceTable = priceTable
    self.maxCost = options.maxCost
    self.maxRequests = options.maxRequests
  }

  /// 送る前に予約する見込みのトークン使用量。
  ///
  /// アプリ（iOS の `CloudRefinementBudget.expectedUsage`、macOS の `SessionRefinementPipeline.expectedUsage`）と同じ式で、
  /// 本番の `RefinementPromptBuilder` が組み立てた指示文のバイト数を入力トークンの上限の目安にし、出力は応答の最大トークン数とする。
  static func expectedUsage(for request: RefinementRequest, maxOutputTokens: Int) -> TokenUsage {
    let promptBytes =
      RefinementPromptBuilder().build(request).map { $0.system.utf8.count + $0.user.utf8.count }
      ?? request.text.utf8.count
    return TokenUsage(inputTokens: promptBytes + 64, outputTokens: maxOutputTokens)
  }

  /// 組み込みの評価セットの発話と辞書語
  public static func builtIn(_ set: EvalOptions.BuiltInSet) -> (
    samples: [EvaluationSample], dictionaryTerms: [String]
  ) {
    switch set {
    case .localBasicFiller:
      (
        LocalBasicFillerEvaluationSet.samples.map { $0.evaluationSample() },
        LocalBasicFillerEvaluationSet.dictionaryTerms
      )
    }
  }

  /// 評価セットの JSON を読む。整形結果と意味改変の判定は書き直すため捨てる
  public static func samples(fromJSON data: Data) throws(EvalPlanError) -> [EvaluationSample] {
    let decoded: [EvaluationSample]
    do {
      decoded = try JSONDecoder().decode([EvaluationSample].self, from: data)
    } catch {
      throw .invalidEvaluationSet
    }
    do throws(EvaluationSampleError) {
      try EvaluationSample.validate(decoded)
    } catch {
      throw .invalidEvaluationSample(error)
    }
    return decoded.map { $0.replacingRefinement(with: nil) }
  }

  private static func today() throws(PricingError) -> CivilDate {
    let components = Calendar(identifier: .gregorian).dateComponents(
      [.year, .month, .day], from: Date())
    return try CivilDate(
      year: components.year ?? 1970, month: components.month ?? 1, day: components.day ?? 1)
  }
}

/// 計画を作れない理由。発話本文は含めない
public enum EvalPlanError: Error, Hashable, Sendable {
  case invalidPricing
  case invalidDictionaryTerm
  case invalidEvaluationSet
  /// 評価セットの不備（識別子だけを持つ）
  case invalidEvaluationSample(EvaluationSampleError)
  /// 単価表で見込み費用を計算できない
  case cannotEstimate

  public var message: String {
    switch self {
    case .invalidPricing: "単価・通貨の値が正しくありません"
    case .invalidDictionaryTerm: "辞書語が正しくありません"
    case .invalidEvaluationSet: "評価セットの JSON を読めません（EvaluationSample の配列にしてください）"
    case .invalidEvaluationSample(let error): "評価セットに不備があります: \(error)"
    case .cannotEstimate: "見込み費用を計算できません"
    }
  }
}

extension EvaluationSample {
  /// 整形結果を差し替え、意味改変の判定を捨てたもの（判定は整形結果に対するものなので引き継がない）
  func replacingRefinement(with refinedOutput: String?) -> EvaluationSample {
    EvaluationSample(
      id: id, category: category, reference: reference, terms: terms, sttOutput: sttOutput,
      refinedOutput: refinedOutput, meaningChanges: nil, fillers: fillers,
      selfCorrections: selfCorrections)
  }
}
