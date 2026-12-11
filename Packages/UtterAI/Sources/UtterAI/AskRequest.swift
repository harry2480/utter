import UtterCore

/// 質問に添えた文（ASK-03）。添えると選んだときだけ読む
public struct AskAttachment: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case selection
    case clipboard
  }

  public let kind: Kind
  public let text: String

  public init(kind: Kind, text: String) {
    self.kind = kind
    self.text = text
  }
}

/// 同じ会話のこれまでのやり取り（ASK-06）
public struct AskExchange: Hashable, Sendable {
  public let question: String
  public let attachments: [AskAttachment]
  public let answer: String

  public init(question: String, attachments: [AskAttachment] = [], answer: String) {
    self.question = question
    self.attachments = attachments
    self.answer = answer
  }
}

/// 質問の上限（ASK-07。暫定）
public enum AskLimits {
  /// 1回の質問の文字数
  public static let maxQuestionCharacters = 2_000
  /// 添える文（これまでのやり取りで添えたものと今回の合計）の文字数
  public static let maxAttachmentCharacters = 10_000
  /// 1つの会話の往復数（今回を含む）
  public static let maxTurns = 10
  /// 1回の送信に含まれる会話全体（これまでの質問・添えた文・回答と、今回の質問・添えた文）の文字数
  public static let maxConversationCharacters = 30_000
}

/// 気軽に聞くの1回の送信（ASK-02・03・06・07, #444）。
///
/// 送るのは打った質問・添えると選んだ文・同じ会話のこれまでのやり取り・スタイル区分だけ（CTX-03）。
/// 前面のアプリの名前・ウィンドウタイトル・URL は持たない
public struct AskRequest: Hashable, Sendable {
  public let question: String
  public let attachments: [AskAttachment]
  public let history: [AskExchange]
  /// 前面のアプリのスタイル区分。添えない設定なら `nil`
  public let style: RefinementStyle?
  public let destination: CloudAIProviderKind

  public init(
    question: String, attachments: [AskAttachment] = [], history: [AskExchange] = [],
    style: RefinementStyle? = nil, destination: CloudAIProviderKind = .claude
  ) {
    self.question = question
    self.attachments = attachments
    self.history = history
    self.style = style
    self.destination = destination
  }

  /// 送信に要る同意（質問の同意。整形・Edit・翻訳の同意では送らない, AC-06）
  public var transmission: CloudTransmission { .ask(destination) }

  /// 実際に送るこれまでのやり取り。回答が空のやり取り（回答が届く前に止めたなど）は、質問ごと送らない。
  /// 空の assistant の本文は Claude が受け付けず、その会話で続けて質問できなくなるため
  var sentHistory: [AskExchange] {
    history.filter { !$0.answer.allSatisfy(\.isWhitespace) }
  }

  /// 送れない依頼なら理由を返す（送る前に確かめ、送らない）。
  /// 添える文と会話の文字数は、実際に送るもの（`sentHistory` と今回の質問・添えた文）で数える（ASK-07）
  public var issue: AskRequestIssue? {
    if question.allSatisfy(\.isWhitespace) { return .emptyQuestion }
    if question.count > AskLimits.maxQuestionCharacters { return .questionTooLong }
    if history.count + 1 > AskLimits.maxTurns { return .tooManyTurns }
    let attachmentCount =
      (sentHistory.flatMap(\.attachments) + attachments).reduce(0) { $0 + $1.text.count }
    if attachmentCount > AskLimits.maxAttachmentCharacters { return .attachmentsTooLong }
    let historyCount = sentHistory.reduce(0) { $0 + $1.question.count + $1.answer.count }
    if historyCount + question.count + attachmentCount > AskLimits.maxConversationCharacters {
      return .conversationTooLong
    }
    return nil
  }
}

/// 送らなかった質問の理由（ASK-07）
public enum AskRequestIssue: Hashable, Sendable {
  case emptyQuestion
  case questionTooLong
  case attachmentsTooLong
  case tooManyTurns
  case conversationTooLong
}

// 質問・添えた文・回答をログに出さないよう、文字列表現とリフレクションには文字数・件数だけを出す
extension AskRequest: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "AskRequest(questionLength: \(question.count), attachments: \(attachments.count), history: \(history.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "questionLength": question.count, "attachments": attachments.count,
        "history": history.count,
      ])
  }
}

extension AskAttachment: CustomStringConvertible, CustomReflectable {
  public var description: String { "AskAttachment(kind: \(kind.rawValue), length: \(text.count))" }

  public var customMirror: Mirror {
    Mirror(self, children: ["kind": kind, "length": text.count])
  }
}

extension AskExchange: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "AskExchange(questionLength: \(question.count), attachments: \(attachments.count), answerLength: \(answer.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "questionLength": question.count, "attachments": attachments.count,
        "answerLength": answer.count,
      ])
  }
}
