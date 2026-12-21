import Synchronization
import UtterCore

/// 質問の出来事（ASK-05, #444）。`finished` か `failed` で終わる
public enum AskEvent: Hashable, Sendable {
  /// それまでに届いた回答の全体。届くたびに返す
  case partial(String)
  /// 回答が最後まで届いた
  case finished(AskAnswer)
  case failed(AskFailure)
}

/// 届いた回答
public struct AskAnswer: Hashable, Sendable {
  public let text: String
  public let usage: TokenUsage?

  public init(text: String, usage: TokenUsage?) {
    self.text = text
    self.usage = usage
  }
}

/// 回答を得られなかった理由（ASK-07・08）。本文は持たない
public enum AskFailure: Error, Hashable, Sendable {
  /// 送る前に分かった理由（文字数・往復数の上限など）。送っていない
  case request(AskRequestIssue)
  /// 送れなかった・届かなかった（同意なし・機密入力・予算・通信・打ち切り・拒否など）
  case stream(AIStreamFailure)
  /// 最後まで届いたが空
  case emptyAnswer
}

/// 質問を1回送り、回答を届いた順に返す（本番は `AskRouter`、テストは `StubAskSender`）
public protocol AskSending: Sendable {
  /// - Parameters:
  ///   - consent: 最新の同意状態。質問の同意（`.ask`）がなければ送らない（AC-06）。予約の前と送る直前に呼ぶ
  ///   - budget: 予算上限の設定（AI-04, AI-05）。`nil` なら予約しない
  ///   - sensitivity: その時点の前面の判定。機密入力なら質問も送らない（ASK-04）。送る前と送る直前に呼ぶ
  ///   - didSend: 送って予約を確定した後に1回だけ呼ぶ（統計の記録, AI-08）。送らなかったときは呼ばない
  ///   - didFinish: 送った・送らなかったにかかわらず、送信の処理（予約の確定と `didSend`）を終えた後に1回だけ呼ぶ。
  ///     読む側が並びを止めた後にも呼ぶ
  func ask(
    _ request: AskRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void,
    didFinish: @escaping @Sendable () -> Void
  ) -> StoppableAsyncStream<AskEvent>
}

/// 質問の送信経路（ASK-02・04・05・06・07, #444）。
///
/// 質問1回につき Claude へ1回だけ送り、回答を届いた順に返す。
/// - 文字数・往復数の上限を先に確かめ、超えれば送らない
/// - 同意（質問の同意だけ。整形・Edit・翻訳の同意では送らない）・機密・予算は `AIStreamingSender` が送る前と送る直前に確かめる。
///   機密・除外アプリ・パスワード欄（判定できないときを含む）では、打った質問も送らない（ASK-04）
/// - 道具（検索・外部の操作）は渡さない（ASK-02）
/// - 読む側が並びを捨てるか読む Task を取り消すと通信を止め（溜まっていた回答の断片も返さない）、推定費用は届いた使用量で確定する（ASK-05）。届いた分は `partial` で受け取り済み
/// - 失敗しても自動で送り直さず、別の送信先へ切り替えない（AI-04）
public struct AskRouter: AskSending {
  public let sender: AIStreamingSender
  public let builder: AskPromptBuilder

  public init(sender: AIStreamingSender, builder: AskPromptBuilder = AskPromptBuilder()) {
    self.sender = sender
    self.builder = builder
  }

  public func ask(
    _ request: AskRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void = { _ in },
    didFinish: @escaping @Sendable () -> Void = {}
  ) -> StoppableAsyncStream<AskEvent> {
    let sender = sender
    let builder = builder
    // 途中の回答はその時点までの全文を持つため、読む側が遅れても最新の1つだけを残す。
    // 最後の `finished`・`failed` はいちばん新しい出来事なので、置き換えられずに届く
    return StoppableAsyncStream(
      AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
        let task = Task {
          defer { continuation.finish() }
          if let issue = request.issue {
            continuation.yield(.failed(.request(issue)))
            didFinish()
            return
          }
          let (messages, _) = builder.build(request)
          var answer = ""
          for await event in sender.send(
            messages, as: request.transmission, consent: consent, budget: budget,
            sensitivity: sensitivity, didSend: didSend, didFinish: didFinish)
          {
            switch event {
            case .text(let text):
              answer += text
              continuation.yield(.partial(answer))
            case .usage, .pageContentLimited:
              break
            case .finished(let usage):
              if answer.allSatisfy(\.isWhitespace) {
                AILog.response.notice("質問の回答が空でした: 全体=\(answer.count, privacy: .public)文字")
                continuation.yield(.failed(.emptyAnswer))
              } else {
                continuation.yield(.finished(AskAnswer(text: answer, usage: usage)))
              }
              return
            case .failed(let failure):
              continuation.yield(.failed(.stream(failure)))
              return
            }
          }
        }
        continuation.onTermination = { _ in task.cancel() }
      })
  }
}

/// テスト用の質問の送信。決めた出来事を返し、受け取った依頼を記録する。ネットワークに出ず、同意も確かめない
/// （同意・機密・予算の確認は `AskRouter` のテストで確かめる）
public final class StubAskSender: AskSending {
  private let events: @Sendable (AskRequest) -> [AskEvent]
  private let received = Mutex<[AskRequest]>([])

  public init(events: @escaping @Sendable (AskRequest) -> [AskEvent]) {
    self.events = events
  }

  public convenience init(_ events: [AskEvent]) {
    self.init { _ in events }
  }

  /// 受け取った依頼（呼び出し順）
  public var receivedRequests: [AskRequest] {
    received.withLock { $0 }
  }

  public func ask(
    _ request: AskRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void,
    didFinish: @escaping @Sendable () -> Void = {}
  ) -> StoppableAsyncStream<AskEvent> {
    received.withLock { $0.append(request) }
    let events = events(request)
    return StoppableAsyncStream(
      AsyncStream { continuation in
        for event in events { continuation.yield(event) }
        continuation.finish()
        didFinish()
      })
  }
}

// 回答をログに出さないよう、文字列表現とリフレクションには文字数だけを出す
extension AskAnswer: CustomStringConvertible, CustomReflectable {
  public var description: String { "AskAnswer(length: \(text.count))" }

  public var customMirror: Mirror {
    Mirror(self, children: ["length": text.count])
  }
}

extension AskEvent: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .partial(let text): "partial(\(text.count) characters)"
    case .finished(let answer): "finished(\(answer))"
    case .failed(let failure): "failed(\(failure))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["event": description])
  }
}
