import Foundation
import UtterAI
import UtterEvaluation

/// 結果の JSON。utter-eval が読む `EvaluationSample` の配列で、各要素に整形の結果の区分（`cloudRefinement`）を足す。
///
/// utter-eval は知らないキーを読み飛ばすため、そのまま `utter-eval <結果.json>` で集計できる。
/// `refinedOutput` は検証を通った発話だけに書く（検証で弾かれた・送れなかった発話は、除去成功率の分母に入らない）。
public enum ResultWriter {
  public static func encode(_ records: [EvalRecord]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(records.map(OutputSample.init))
  }
}

/// `EvaluationSample` のキーに `cloudRefinement` を足して書き出す
struct OutputSample: Encodable {
  let sample: EvaluationSample
  let cloudRefinement: CloudRefinementRecord

  init(_ record: EvalRecord) {
    sample = record.sample
    cloudRefinement = CloudRefinementRecord(record)
  }

  private enum CodingKeys: String, CodingKey {
    case cloudRefinement
  }

  func encode(to encoder: any Encoder) throws {
    try sample.encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(cloudRefinement, forKey: .cloudRefinement)
  }
}

/// 1発話の整形の結果の区分・トークン数・推定費用。本文は持たない
struct CloudRefinementRecord: Codable, Hashable {
  /// `refined` / `validationFailed` / `providerFailed` / `notSent`
  let status: String
  /// 検証の失敗の項目・プロバイダーの失敗の種類・送らなかった理由
  let reason: String?
  let inputTokens: Int?
  let outputTokens: Int?
  /// 予算の台帳に記録した推定費用（10進数の文字列）
  let estimatedCost: String?
  let currency: String?

  init(_ record: EvalRecord) {
    status = record.status.name
    reason = record.status.reason
    inputTokens = record.usage?.inputTokens
    outputTokens = record.usage?.outputTokens
    estimatedCost = record.recordedCost.map { "\($0.amount)" }
    currency = record.recordedCost?.currency.code
  }
}

/// 標準出力に出す集計。件数・トークン数・推定費用だけで、本文は含めない
public struct EvalSummary: Hashable, Sendable {
  public let total: Int
  /// 区分名と理由ごとの件数（`refined` は理由なし）
  public let counts: [String: Int]
  public let inputTokens: Int
  public let outputTokens: Int
  public let recordedCost: Decimal

  public init(_ records: [EvalRecord]) {
    total = records.count
    var counts: [String: Int] = [:]
    for record in records {
      let key = [record.status.name, record.status.reason].compactMap(\.self).joined(
        separator: ": ")
      counts[key, default: 0] += 1
    }
    self.counts = counts
    inputTokens = records.compactMap(\.usage?.inputTokens).reduce(0, +)
    outputTokens = records.compactMap(\.usage?.outputTokens).reduce(0, +)
    recordedCost = records.compactMap(\.recordedCost?.amount).reduce(0, +)
  }

  public func lines(currency: String) -> [String] {
    ["結果（\(total) 件）:"]
      + counts.sorted { $0.key < $1.key }.map { "  \($0.key): \($0.value) 件" }
      + [
        "トークン: 入力 \(inputTokens) / 出力 \(outputTokens)",
        "推定費用（単価表からの推定。請求額ではない）: \(recordedCost) \(currency)",
      ]
  }
}
