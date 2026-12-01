import UtterCore

/// Compose（iOS-11）でクラウド AI へ送ってよいと確かめた送信内容。送信先への Compose の同意を確かめてからだけ作れる（AC-06）。
///
/// 持つのは話した指示の STT テキストと送信先だけ。入力欄の既存本文・ウィンドウ・URL などの文脈は持たない（CTX-03）
public struct ComposeTransmission: Hashable, Sendable {
  /// 同意を確かめた送信先
  public let provider: CloudAIProviderKind
  /// 何を書くかを話した指示の STT テキスト。文章作成の指示としてだけ解釈する（TXT-04 の Compose の例外）
  public let instruction: String

  /// - Throws: 指示が空なら `.emptyInstruction`、送信先への Compose の同意がなければ `.transmissionNotConsented`
  public init(
    instruction: String, to provider: CloudAIProviderKind, consent: ConsentState
  ) throws(ComposeTransmissionError) {
    guard !instruction.allSatisfy(\.isWhitespace) else { throw .emptyInstruction }
    guard consent.allows(.compose(provider)) else { throw .transmissionNotConsented(provider) }
    self.provider = provider
    self.instruction = instruction
  }
}

/// Compose の送信内容を作れなかった理由。本文は持たない
public enum ComposeTransmissionError: Error, Hashable, Sendable {
  /// 指示が空
  case emptyInstruction
  /// 送信先への Compose の送信に同意していない（整形の同意では作れない）
  case transmissionNotConsented(CloudAIProviderKind)
}

/// Compose でクラウド AI へ送る入力（iOS-11, CTX-03）。
///
/// 持てるのは指示の STT テキスト・辞書語・送信先だけ。`ComposeTransmission`（同意を確かめた値）からしか作れない。
/// プロパティを足す場合は CTX-03 に照らして可否を判断し、`ComposeRequestTests` のプロパティの検査も更新する
public struct ComposeRequest: Hashable, Sendable {
  /// 同意を確かめた送信先。`ComposeRouter` はプロバイダーの送信先と一致しなければ送信しない
  public let destination: CloudAIProviderKind
  /// 何を書くかを話した指示の STT テキスト
  public let instruction: String
  /// 表記を保つ辞書語
  public let dictionaryTerms: [String]

  /// 送信の直前に `ComposeRouter` が確かめる同意
  public var requiredConsent: CloudTransmission { .compose(destination) }

  public init(_ transmission: ComposeTransmission, dictionaryTerms: [String] = []) {
    destination = transmission.provider
    instruction = transmission.instruction
    self.dictionaryTerms = dictionaryTerms
  }
}

// 指示・辞書語をログに出さないよう、文字列表現とリフレクションには件数と文字数だけを出す。
extension ComposeRequest: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "ComposeRequest(destination: \(destination), instructionLength: \(instruction.count), dictionaryTerms: \(dictionaryTerms.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "destination": destination, "instructionLength": instruction.count,
        "dictionaryTerms": dictionaryTerms.count,
      ])
  }
}

extension ComposeTransmission: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "ComposeTransmission(provider: \(provider), instructionLength: \(instruction.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["provider": provider, "instructionLength": instruction.count])
  }
}

/// Compose の文章を作るクラウド AI（iOS-11）。
public protocol AIComposeProvider: Sendable {
  /// 送信先。`ComposeRouter` が送信前に、この送信先への Compose の同意を確かめる（AC-06）。実際の通信先と必ず一致させる
  var destination: CloudAIProviderKind { get }

  /// 指示に従って作った文章を返す。応答の検証は呼び出し側が行う。
  ///
  /// 同意と予算はここでは確かめない。アプリからは直接呼ばず、必ず `ComposeRouter` を通す（AC-06, AI-04）
  func compose(_ request: ComposeRequest) async throws(AIProviderError) -> RefinementResponse
}
