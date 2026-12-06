/// `ComposeRouter` の結果。下書きか、作れなかった理由を持つ（iOS-11）。
///
/// 作れなかったときにローカルで文章を作らない（呼び出し側は、Local Basic で整えた指示の文字起こしを「指示だけ」として残す）
public struct ComposeOutcome: Hashable, Sendable {
  public enum Content: Hashable, Sendable {
    /// 作った文章（下書き）
    case draft(String)
    /// 作れなかった
    case notComposed(ComposeFailureReason)
  }

  public let content: Content
  /// クラウドが応答した場合のトークン使用量（AI-05）。検証失敗の場合も、課金されているため残す
  public let usage: TokenUsage?

  public init(content: Content, usage: TokenUsage? = nil) {
    self.content = content
    self.usage = usage
  }

  /// 下書き。作れなかった場合は `nil`
  public var draft: String? {
    guard case .draft(let text) = content else { return nil }
    return text
  }

  /// 作れなかった理由。下書きがあれば `nil`
  public var failureReason: ComposeFailureReason? {
    guard case .notComposed(let reason) = content else { return nil }
    return reason
  }
}

/// Compose で文章を作れなかった理由（AI-06 の区分を含む）。本文は持たない
public enum ComposeFailureReason: Hashable, Sendable {
  /// 指示が空。送信しない
  case emptyInstruction
  /// 送信先への Compose の同意がない。プロバイダーは呼ばない（AC-06）
  case consentNotGranted
  /// 同意を確かめた送信先と、プロバイダーの送信先が違う。プロバイダーは呼ばない（AC-06）
  case destinationMismatch
  /// 入力先が機密入力のため送信しない（7章, AC-12）
  case sensitiveInputSuppressed
  /// プロバイダーが失敗した。予算超過は `.budgetExceeded`、予算を確かめられないときは `.budgetUnverifiable`、
  /// 上限時間の超過は `.timeout`
  case providerFailed(AIProviderError)
  /// 応答が検証を通らなかった
  case validationFailed(ComposeValidationFailure)
}

// 下書きをログに出さないよう、文字列表現とリフレクションには種類と文字数だけを出す。
extension ComposeOutcome: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "ComposeOutcome(content: \(content), usage: \(usage.map(String.init(describing:)) ?? "nil"))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["content": content, "usage": usage as Any])
  }
}

extension ComposeOutcome.Content: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .draft(let text): "draft(length: \(text.count))"
    case .notComposed(let reason): "notComposed(\(reason))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
