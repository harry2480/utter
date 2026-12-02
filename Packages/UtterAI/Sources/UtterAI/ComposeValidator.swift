/// Compose の応答が下書きとして使えるかを判定する（iOS-11, TXT-04）。
///
/// 文章を作ること自体が目的のため、整形の検証（保護対象の保持・文字数比・意味を創作しない）は当てはめない。
/// 空・長さの上限超え・前置き・拒否文の応答だけを除く。下書きは利用者がプレビューで確かめてから入れる
public struct ComposeValidator: Sendable {
  /// 作る文章の長さの上限（文字数）の既定値。実機で見直す（#276 の仮置き）
  public static let defaultMaximumLength = 1_000

  /// 文章作成のメタ発話であることが明らかな前置きの句。整形の前置きの句（「以下が」「Here is the」など）は、
  /// 作った文章そのものの書き出しになりうるため引き継がない
  public static let defaultPreamblePhrases = [
    "作成しました", "作成した文章", "下書きです", "下書きを作成", "文章を作成", "以下の文章を", "Here's a draft",
    "Here is a draft",
  ]

  /// 断りの文章を頼んでいることを示す語。指示に含まれていれば、拒否の句があっても頼まれた断りの文章とみなし、
  /// 拒否文として捨てない（「今回のご依頼には対応いたしかねます」などの下書きを守る）
  public static let defaultDeclineRequestWords = [
    "断", "辞退", "見送", "decline", "refuse", "reject", "turn down",
  ]

  /// 文章の長さの上限。プロンプト（`ComposePromptBuilder`）は既定値の 1,000 文字を書くため、既定値以外はテストのためだけに使う
  public let maximumLength: Int
  /// 指示になく、応答の先頭にあれば文章以外の出力とみなす前置きの句
  public let preamblePhrases: [String]
  /// 指示になく、応答のどこかにあれば文章以外の出力とみなす拒否の句
  public let refusalPhrases: [String]
  /// 指示に含まれていれば、拒否の句を調べない語（断りの文章の依頼）
  public let declineRequestWords: [String]

  public init(
    maximumLength: Int = ComposeValidator.defaultMaximumLength,
    preamblePhrases: [String] = ComposeValidator.defaultPreamblePhrases,
    refusalPhrases: [String] = RefinementValidationConfiguration.defaultRefusalPhrases,
    declineRequestWords: [String] = ComposeValidator.defaultDeclineRequestWords
  ) {
    self.maximumLength = max(1, maximumLength)
    self.preamblePhrases = preamblePhrases.filter { !$0.isEmpty }
    self.refusalPhrases = refusalPhrases.filter { !$0.isEmpty }
    self.declineRequestWords = declineRequestWords.filter { !$0.isEmpty }.map { $0.lowercased() }
  }

  /// 応答に問題があれば最初に見つかった理由を返し、問題がなければ `nil` を返す
  public func validate(_ draft: String, for request: ComposeRequest) -> ComposeValidationFailure? {
    if draft.allSatisfy(\.isWhitespace) {
      return .empty
    }
    if draft.count > maximumLength {
      return .tooLong
    }
    let instruction = request.instruction.lowercased()
    let requestsDecline = declineRequestWords.contains { instruction.contains($0) }
    if RefinementValidator.containsAddedPhrase(
      preamblePhrases, in: draft, original: request.instruction, prefixOnly: true)
      || (!requestsDecline
        && RefinementValidator.containsAddedPhrase(
          refusalPhrases, in: draft, original: request.instruction, prefixOnly: false))
    {
      return .preambleOrRefusal
    }
    return nil
  }
}

/// Compose の応答を下書きとして使えないと判定した理由。本文は持たない
public enum ComposeValidationFailure: Hashable, Sendable, CaseIterable {
  /// 空応答
  case empty
  /// 長さの上限を超えた
  case tooLong
  /// 前置き・拒否文などの文章以外の出力
  case preambleOrRefusal
}
