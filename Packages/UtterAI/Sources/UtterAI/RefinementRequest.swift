import Foundation
import UtterCore

/// 整形プロバイダーへの入力。
///
/// 持てるのは STT テキスト・整形モード・スタイル区分・辞書語（とその読み）・利用者が書いたカスタム指示と、本文の中の保護する語だけで、
/// ウィンドウタイトル・入力欄の既存本文・URL などの文脈は持たない（CTX-03）。
/// プロパティを足す場合は CTX-03 に照らして可否を判断し、`RefinementRequestTests` のサイズ検査も更新する。
public struct RefinementRequest: Hashable, Sendable {
  /// 整形対象の STT テキスト。指示ではなくデータとして扱う（TXT-04）
  public let text: String
  public let mode: RefinementMode
  public let style: RefinementStyle
  /// 表記を保つ辞書語
  public let dictionaryTerms: [String]
  /// 辞書語の読み（表記 → ひらがな, TXT-03）。辞書語の一部で、新しい文脈ではない。読みのある辞書語だけを持つ。
  /// クラウド整形のプロンプトで辞書語に添え、同音の別の表記で認識された語を辞書語に直せるようにする
  public let termReadings: [String: String]
  /// 記号の名前の変換で記号を含むようになった語（TXT-05。`src/app` など）。`text` の一部で、新しい文脈ではない。
  /// プロンプトには入れず、Local Basic の保護と応答の検証（TXT-02）にだけ使う
  public let protectedTerms: [String]
  /// 利用者が設定に書いたカスタム指示（書式・トーン・句読点の好み, #298）。書き方の希望としてだけ扱い、整形の規則より優先しない。
  /// 前後の空白を除いて空なら `nil`。`maximumCustomInstructionLength` 文字を超える分は切る
  public let customInstruction: String?

  /// カスタム指示の長さの上限（文字数）
  public static let maximumCustomInstructionLength = 500

  public init(
    text: String,
    mode: RefinementMode,
    style: RefinementStyle = .standard,
    dictionaryTerms: [String] = [],
    termReadings: [String: String] = [:],
    protectedTerms: [String] = [],
    customInstruction: String? = nil
  ) {
    self.text = text
    self.mode = mode
    self.style = style
    self.dictionaryTerms = dictionaryTerms
    let spellings = Set(dictionaryTerms)
    self.termReadings = termReadings.filter { spellings.contains($0.key) }
    self.protectedTerms = protectedTerms
    self.customInstruction = Self.normalizedInstruction(customInstruction)
  }

  static func normalizedInstruction(_ instruction: String?) -> String? {
    guard let trimmed = instruction?.trimmingCharacters(in: .whitespacesAndNewlines),
      !trimmed.isEmpty
    else { return nil }
    return String(trimmed.prefix(maximumCustomInstructionLength))
  }

  /// 保護対象として扱う語（辞書語と、記号を含むようになった語）
  public var termsToPreserve: [String] {
    dictionaryTerms + protectedTerms
  }
}

// 発話本文と辞書語をログに出さないよう、文字列表現とリフレクションには件数と文字数だけを出す。
extension RefinementRequest: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "RefinementRequest(mode: \(mode), style: \(style), length: \(text.count), dictionaryTerms: \(dictionaryTerms.count), termReadings: \(termReadings.count), protectedTerms: \(protectedTerms.count), customInstructionLength: \(customInstruction?.count ?? 0))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "mode": mode, "style": style, "length": text.count,
        "dictionaryTerms": dictionaryTerms.count, "termReadings": termReadings.count,
        "protectedTerms": protectedTerms.count,
        "customInstructionLength": customInstruction?.count ?? 0,
      ]
    )
  }
}
