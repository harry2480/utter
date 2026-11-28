import UtterCore

/// 同意を確認したうえで、利用者が今話して整形した自分の文章を、声の指示で書き換えるためにクラウド AI へ送る内容
/// （iOS-04, AC-06）。
///
/// 送るのは、挿入前に確かめている自分の発話の整形結果だけで、入力欄の既存の本文は含めない（CTX-03）。
/// 自分の発話を整形のために送るのと同じ範囲のため、送信には整形（`textRefinement`）への同意を使う。
/// この初期化子でしか作れないため、これを受け取る送信経路は整形への同意なしには呼び出せない。
public struct OwnUtteranceRevisionTransmission: Hashable, Sendable {
  /// 同意済みの送信先
  public let provider: CloudAIProviderKind
  /// 書き換える文章。指示ではなく編集対象のデータとして扱う（TXT-04）
  public let text: String

  /// - Throws: 文章が空なら `.emptyText`、送信先への整形の同意がなければ `.transmissionNotConsented`
  public init(
    text: String, to provider: CloudAIProviderKind, consent: ConsentState
  ) throws(OwnUtteranceRevisionError) {
    guard !text.allSatisfy(\.isWhitespace) else {
      throw .emptyText
    }
    guard consent.allows(.textRefinement(provider)) else {
      throw .transmissionNotConsented(provider)
    }
    self.provider = provider
    self.text = text
  }
}

/// 自分の発話を書き換えるための送信内容を作れなかった理由。本文は持たない。
public enum OwnUtteranceRevisionError: Error, Hashable, Sendable {
  /// 書き換える文章が空
  case emptyText
  /// 送信先への整形の送信に同意していない
  case transmissionNotConsented(CloudAIProviderKind)
}

// 文章をログに出さないよう、文字列表現とリフレクションには文字数だけを出す。
extension OwnUtteranceRevisionTransmission: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "OwnUtteranceRevisionTransmission(provider: \(provider), textLength: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
