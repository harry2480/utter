import Foundation
import Synchronization
import UtterCore

/// 応答を届いた順に受け取る送信（SSE）で送る内容（#436）。翻訳（TRN-*）・質問（ASK-*）のルーターが組み立てる。
///
/// 本文（選択テキスト・質問・回答）を持つため、文字列表現とリフレクションには数だけを出す。
public struct AIMessagesRequest: Hashable, Sendable {
  /// やり取りの1件
  public struct Message: Hashable, Sendable {
    public enum Role: String, Hashable, Sendable {
      case user
      case assistant
    }

    public let role: Role
    public let content: String

    public init(role: Role, content: String) {
      self.role = role
      self.content = content
    }
  }

  public let system: String
  /// やり取り。最初と最後は利用者（`user`）にする
  public let messages: [Message]
  /// 応答の最大トークン数。`nil` なら送信先の設定（`ClaudeProvider.Configuration.maxTokens`）を使う
  public let maxTokens: Int?
  /// 送信先にページを読ませる道具（URL 翻訳, TRN-19）。`nil` なら道具を渡さない
  public let webFetch: AIWebFetch?

  public init(
    system: String, messages: [Message], maxTokens: Int? = nil, webFetch: AIWebFetch? = nil
  ) {
    self.system = system
    self.messages = messages
    self.maxTokens = maxTokens
    self.webFetch = webFetch
  }
}

/// 送信先の側でページを読ませる道具（Claude の web fetch, URL 翻訳 TRN-19）の設定。
///
/// 読めるのは利用者のメッセージに書いた URL だけで、1回の送信で1回だけ読む。読んだ本文は `maxContentTokens` までにする
public struct AIWebFetch: Hashable, Sendable {
  /// 読んだ本文の上限（トークン）。超える分は送信先が切り捨てる
  public let maxContentTokens: Int

  /// - Parameter maxContentTokens: 負の値は 0 にする（予算で少なめに数えないため）
  public init(maxContentTokens: Int) {
    self.maxContentTokens = max(0, maxContentTokens)
  }
}

/// ページを読めなかった理由（URL 翻訳, TRN-19）。URL・本文は持たない
public enum AIWebFetchFailure: Hashable, Sendable {
  /// 送信先がページを読みに行かなかった
  case notFetched
  /// ページを開けなかった（HTTP の失敗など）
  case notAccessible
  /// 読むことを許されない URL（社内の住所・robots.txt・形の崩れた URL など）
  case notAllowed
  /// 読めない種類・大きさのページ
  case unsupportedContent
  /// 送信先の混雑・内部の失敗
  case unavailable

  /// 送信先の `error_code` を対応づける
  init(errorCode: String?) {
    switch errorCode {
    case "url_not_accessible": self = .notAccessible
    case "url_not_allowed", "url_not_in_prior_context", "invalid_tool_input", "url_too_long":
      self = .notAllowed
    case "unsupported_content_type", "content_too_large": self = .unsupportedContent
    default: self = .unavailable
    }
  }
}

extension AIMessagesRequest.Message: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "Message(role: \(role.rawValue), length: \(content.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["role": role.rawValue, "length": content.count])
  }
}

extension AIMessagesRequest: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "AIMessagesRequest(messages: \(messages.count), maxTokens: \(maxTokens.map(String.init) ?? "nil"), webFetch: \(webFetch != nil))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["messages": messages.count, "maxTokens": maxTokens as Any])
  }
}

/// 届いた順に返す出来事（#436）。`finished` か `failed` で終わり、その後は何も返さない。
public enum AIStreamEvent: Hashable, Sendable {
  /// 本文の断片。ページを読ませる送信（TRN-19）では、ページを読み終えた進み具合の印として空の文字列が来ることがある
  case text(String)
  /// ここまでに分かったトークン使用量（累計）。送信先が知らせるたびに返す
  case usage(TokenUsage)
  /// 最後まで届いた。使用量が分からなければ `nil`
  case finished(TokenUsage?)
  /// 失敗した。それまでに届いた断片を使うかは呼び出し側が決める
  case failed(AIStreamFailure)
  /// 読ませたページの本文が長く、読める上限（`AIWebFetch.maxContentTokens`）まで読んだとみられる。
  /// 後ろが切り捨てられた見込みが高い（送信先は切り捨てたかを知らせないため、読んだ本文の長さから推し量る）
  case pageContentLimited
}

// 本文をログに出さないよう、文字列表現には断片の文字数だけを出す。
extension AIStreamEvent: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .text(let text): "text(\(text.count) characters)"
    case .usage(let usage): "usage(\(usage.inputTokens), \(usage.outputTokens))"
    case .finished(let usage):
      "finished(\(usage.map { "\($0.inputTokens), \($0.outputTokens)" } ?? "nil"))"
    case .failed(let failure): "failed(\(failure))"
    case .pageContentLimited: "pageContentLimited"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["event": description])
  }
}

/// 届いた順に受け取る送信の失敗（#436）。本文は持たない。
public enum AIStreamFailure: Error, Hashable, Sendable {
  /// 送信の同意がない（AC-06）。送っていない
  case consentNotGranted
  /// 入力先がパスワード欄・機密アプリ・除外アプリ（7章）。送っていない
  case sensitiveInputSuppressed
  /// 送信の種類の送信先と、送信先の口が違う。送っていない
  case destinationMismatch
  /// 送信の失敗（AI-06）と、予算（AI-04）・時間切れ
  case provider(AIProviderError)
  /// 応答の最大トークン数で打ち切られた
  case truncated
  /// 送信先が応答を拒否した
  case refused
  /// 送信先がページを読めなかった（URL 翻訳, TRN-19）。応答は生成され、課金されている
  case pageUnavailable(AIWebFetchFailure)
}

/// 応答を届いた順に返す送信先の口（#436）。本番は `ClaudeProvider`、テストは `StubAIStreamingProvider`。
///
/// 同意・機密入力・予算は確かめない（`AIStreamingSender` で確かめる）。
public protocol AIStreamingProvider: Sendable {
  var destination: CloudAIProviderKind { get }

  /// `request` を1回だけ送り、出来事を届いた順に返す。失敗しても送り直さない（AI-04）。
  ///
  /// 返した並びを読む Task が取り消されるか、並びが捨てられたら、通信を止め、その後は何も返さない。
  func stream(_ request: AIMessagesRequest) -> StoppableAsyncStream<AIStreamEvent>
}

/// 同意・機密入力・予算を確かめてから、応答を届いた順に受け取る送信（#436）。
///
/// - 送る前に、`transmission` への同意と入力先を確かめ、予算があれば見込み費用を予約する。
///   予約を待った後の送る直前にも確かめ直し、変わっていれば送らずに予約を取り消す（`ComposeRouter` と同じ二段）
/// - 予約は、最後まで届けば届いた使用量で確定する。打ち切り・拒否は届いた使用量で、課金されない失敗は取り消す。
///   止めたときは届いた使用量で確定する（ASK-05）。
///   時間切れ・途中の失敗では、出力がどこまで課金されたか分からないため、入力は届いた使用量、
///   出力は見込み（`RefinementBudget.expectedUsage`）以上で確定する。少なめに数えない（AI-05）。
///   ページを読ませる送信（TRN-19）が途中で終わったときは、入力も読んだ本文と読み直しの分を足して多めに数える。
///   どの終わり方でも確定か取り消しを1回だけ行い、二重に数えない
/// - 時間切れは「最初の断片まで」と「全体」で分ける
/// - 失敗しても送り直さず、別の送信先へ切り替えない（AI-04）
public struct AIStreamingSender: Sendable {
  /// 時間切れの上限
  public struct Timeouts: Hashable, Sendable {
    /// 送ってから最初の本文の断片が届くまで
    public let firstChunk: Duration
    /// 送ってから最後まで届くまで
    public let total: Duration

    /// 既定値。実機で見直す（#436 の仮置き）
    public static let `default` = Timeouts(uncheckedFirstChunk: .seconds(15), total: .seconds(120))

    /// - Throws: どちらかが 0 以下か、最初の断片までが全体より長い場合
    public init(firstChunk: Duration, total: Duration) throws(AIStreamingSenderError) {
      guard firstChunk > .zero, total > .zero else { throw .nonPositiveTimeout }
      guard firstChunk <= total else { throw .firstChunkLongerThanTotal }
      self.init(uncheckedFirstChunk: firstChunk, total: total)
    }

    private init(uncheckedFirstChunk firstChunk: Duration, total: Duration) {
      self.firstChunk = firstChunk
      self.total = total
    }

    /// ページを読ませる送信（TRN-19）の待ち時間。全体は `pageReadingTotal` 以上（全文訳は長い）、最初の断片までは
    /// 全体の上限を超えない範囲で `pageReadingFirstChunk` 以上にする（ページの取得と読み込みの時間を見込む）
    public var forPageReading: Timeouts {
      let total = max(total, Self.pageReadingTotal)
      return Timeouts(
        uncheckedFirstChunk: min(total, max(firstChunk, Self.pageReadingFirstChunk)), total: total)
    }

    /// ページを読ませる送信で、全体を待つ時間の下限（ページ本文の全文訳は長い）
    public static let pageReadingTotal: Duration = .seconds(600)

    /// ページを読ませる送信で、最初の断片まで待つ時間の下限
    public static let pageReadingFirstChunk: Duration = .seconds(60)
  }

  public let provider: any AIStreamingProvider
  public let timeouts: Timeouts

  public init(provider: any AIStreamingProvider, timeouts: Timeouts = .default) {
    self.provider = provider
    self.timeouts = timeouts
  }

  /// `request` を送り、出来事を届いた順に返す。`finished` か `failed` で終わる。
  ///
  /// 返した並びを読む Task を取り消すか並びを捨てると、通信を止める（利用者が止めた）。止めた後は何も返さない。
  ///
  /// - Parameters:
  ///   - transmission: 送信の種類。この同意がなければ送らない（AC-06）。送信先は `provider.destination` と同じにする
  ///   - consent: 最新の同意状態を返す。予約の前と、予約を待った後の送る直前に呼ぶ
  ///   - budget: 予算上限の設定（AI-04, AI-05）。`nil` なら予約しない
  ///   - sensitivity: その時点の入力先の判定。`allowsCloudTransmission` でなければ送らない
  ///   - didSend: 送って予約を確定（または取り消し）した後に1回だけ呼ぶ（統計の記録, AI-08）。送らなかったときは呼ばない
  ///   - didFinish: 送った・送らなかったにかかわらず、予約の確定と `didSend` まで終えた後に1回だけ呼ぶ。
  ///     読む側が止めた後も、送信の結果（費用の確定）を待ってから統計を記録・次の予算判定をするために使う
  public func send(
    _ request: AIMessagesRequest,
    as transmission: CloudTransmission,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void = { _ in },
    didFinish: @escaping @Sendable () -> Void = {}
  ) -> StoppableAsyncStream<AIStreamEvent> {
    let provider = provider
    let timeouts = timeouts
    return StoppableAsyncStream(
      AsyncStream { continuation in
        let task = Task {
          await Self.run(
            request, as: transmission, provider: provider, timeouts: timeouts, consent: consent,
            budget: budget, sensitivity: sensitivity, didSend: didSend, continuation: continuation)
          continuation.finish()
          didFinish()
        }
        continuation.onTermination = { _ in task.cancel() }
      })
  }

  private static func run(
    _ request: AIMessagesRequest,
    as transmission: CloudTransmission,
    provider: any AIStreamingProvider,
    timeouts: Timeouts,
    consent: @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @Sendable () -> SensitiveInputDecision,
    didSend: @Sendable (CloudSendReport) -> Void,
    continuation: AsyncStream<AIStreamEvent>.Continuation
  ) async {
    if Task.isCancelled { return }
    let purpose = AILog.label(transmission)
    guard transmission.cloudAIProvider == provider.destination else {
      AILog.send.notice("送りませんでした: 用途=\(purpose, privacy: .public) 理由=destinationMismatch")
      continuation.yield(.failed(.destinationMismatch))
      return
    }
    // ページを読ませる道具は、翻訳の同意で送る URL 翻訳（TRN-19）にだけ渡す
    let isTranslation = if case .translation = transmission { true } else { false }
    if request.webFetch != nil, !isTranslation {
      AILog.send.notice("送りませんでした: 用途=\(purpose, privacy: .public) 理由=webFetchNotAllowed")
      continuation.yield(.failed(.destinationMismatch))
      return
    }
    if let failure = refusal(transmission, consent: consent, sensitivity: sensitivity) {
      AILog.send.notice(
        "送りませんでした: 用途=\(purpose, privacy: .public) 理由=\(AILog.label(failure), privacy: .public)")
      continuation.yield(.failed(failure))
      return
    }

    let reservation: BudgetReservation?
    do throws(CancellationError) {
      switch try await RefinementRouter.reserve(budget) {
      case .success(let reserved):
        reservation = reserved
      case .failure(let error):
        AILog.send.notice(
          "送りませんでした: 用途=\(purpose, privacy: .public) 理由=予算 \(AILog.label(error), privacy: .public)"
        )
        continuation.yield(.failed(.provider(error)))
        return
      }
    } catch {
      return
    }
    // 送る直前に同意と入力先を確かめ直す。予算を使わないときも確かめる
    if let failure = refusal(transmission, consent: consent, sensitivity: sensitivity) {
      AILog.send.notice(
        "送る直前にやめました: 用途=\(purpose, privacy: .public) 理由=\(AILog.label(failure), privacy: .public)"
      )
      if let budget, let reservation {
        await budget.guard.cancel(reservation)
      }
      if !Task.isCancelled {
        continuation.yield(.failed(failure))
      }
      return
    }

    let readsPage = request.webFetch != nil
    AILog.send.notice(
      "送ります: 用途=\(purpose, privacy: .public) ページを読む=\(readsPage, privacy: .public) 予算=\(budget != nil, privacy: .public)"
    )
    let clock = ContinuousClock()
    let progress = StreamProgress(startedAt: clock.now)
    // ページを読ませる送信（TRN-19）は、ページの取得と読み込みの後に最初の本文が届くため、最初の断片までを長く待つ
    let timeouts = readsPage ? timeouts.forPageReading : timeouts
    let ending = await receive(
      request, from: provider, timeouts: timeouts, progress: progress, continuation: continuation)
    let usage = progress.usage
    let result = ending ?? (Task.isCancelled ? .stopped : .failed(.provider(.networkUnavailable)))
    let firstChunk = progress.firstChunkAt.map {
      "\(AILog.milliseconds($0 - progress.startedAt))ms"
    }
    AILog.send.notice(
      "送信を終えました: 用途=\(purpose, privacy: .public) 結果=\(result.logLabel, privacy: .public) 最初の断片まで=\(firstChunk ?? "届かず", privacy: .public) 全体=\(AILog.milliseconds(clock.now - progress.startedAt), privacy: .public)ms 入力=\(usage?.inputTokens ?? -1, privacy: .public) 出力=\(usage?.outputTokens ?? -1, privacy: .public)"
    )

    var recordedCost: RecordedEstimatedCost?
    if let budget, let reservation {
      recordedCost = await settle(
        reservation, in: budget, for: result, usage: usage, webFetch: request.webFetch)
    }
    let isCallerCancelled = Task.isCancelled
    didSend(
      CloudSendReport(
        usage: result.reportedUsage(usage), failure: result.reportedFailure,
        recordedCost: recordedCost, isCallerCancelled: isCallerCancelled))
    if !isCallerCancelled, let event = result.event {
      continuation.yield(event)
    }
  }

  /// 送れない理由。同意・入力先がそろっていれば `nil`
  private static func refusal(
    _ transmission: CloudTransmission,
    consent: @Sendable () -> ConsentState,
    sensitivity: @Sendable () -> SensitiveInputDecision
  ) -> AIStreamFailure? {
    if !consent().allows(transmission) { return .consentNotGranted }
    if !sensitivity().allowsCloudTransmission { return .sensitiveInputSuppressed }
    return nil
  }

  /// 送信先の出来事を、終わりの出来事（`finished`・`failed`）を除いてそのまま流し、終わり方を返す。
  /// 終わりの出来事が届かないまま並びが終わったら `nil`
  private static func receive(
    _ request: AIMessagesRequest,
    from provider: any AIStreamingProvider,
    timeouts: Timeouts,
    progress: StreamProgress,
    continuation: AsyncStream<AIStreamEvent>.Continuation
  ) async -> Ending? {
    await withTaskGroup(of: Ending?.self) { group in
      group.addTask {
        for await event in provider.stream(request) {
          if Task.isCancelled { return nil }
          switch event {
          case .text:
            progress.markFirstChunk()
            continuation.yield(event)
          case .usage(let usage):
            progress.update(usage)
            continuation.yield(event)
          case .pageContentLimited:
            // ページを読んだ結果が届いた印でもあるため、空の本文と同じく応答が進んでいる印にする
            progress.markFirstChunk()
            continuation.yield(event)
          case .finished(let usage):
            if let usage { progress.update(usage) }
            return .finished(usage)
          case .failed(let failure):
            return .failed(failure)
          }
        }
        return nil
      }
      group.addTask {
        do {
          try await Task.sleep(for: timeouts.firstChunk)
          if !progress.hasFirstChunk { return .timedOut }
          try await Task.sleep(for: timeouts.total - timeouts.firstChunk)
          return .timedOut
        } catch {
          // 受け取り終えたか、取り消された
          return nil
        }
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }

  /// 予約を終わり方に応じて1回だけ確定または取り消す（AI-05）
  /// - Parameter webFetch: ページを読ませた送信（TRN-19）の設定。途中で終わったときの入力は、最初に届いた使用量に
  ///   読んだページの本文と、ページを読んだ後に生成し直すときの読み直しの分が入っていないため、多めに数える（AI-05）
  private static func settle(
    _ reservation: BudgetReservation, in budget: RefinementBudget, for ending: Ending,
    usage: TokenUsage?, webFetch: AIWebFetch? = nil
  ) async -> RecordedEstimatedCost? {
    // 途中で終わったページの送信は、読んだページの本文の分が使用量に届いていないことがある
    let partialInput: (TokenUsage) -> Int = {
      // 送信先はページを読んだ後、最初の入力を読み直して生成し直す。呼び出し側の見込みに頼らず、
      // 最初の入力の2回分と読める本文の上限を足した分と、見込みの大きいほうで数える。
      // 本文を含む累計が届いてから終わったときは多めに数えるが、少なめには数えない
      guard let webFetch else { return $0.inputTokens }
      // あふれるときは Int.max にする（予約の確定の前に止まらないように）
      let (doubled, doubledOverflow) = $0.inputTokens.multipliedReportingOverflow(by: 2)
      let (reread, sumOverflow) = doubled.addingReportingOverflow(webFetch.maxContentTokens)
      return max(
        doubledOverflow || sumOverflow ? Int.max : reread, budget.expectedUsage.inputTokens)
    }
    switch ending {
    case .finished(let finalUsage):
      return await budget.guard.settle(reservation, actualUsage: finalUsage ?? usage)
    case .failed(.truncated), .failed(.refused), .failed(.pageUnavailable):
      // 送信先が終わりまで生成し、使用量を知らせた
      return await budget.guard.settle(reservation, actualUsage: usage)
    case .failed(.provider(let error)) where error.isUnbilled:
      await budget.guard.cancel(reservation)
      return nil
    case .stopped:
      // 利用者が止めた。届いた使用量で確定する（ASK-05）。使用量が届く前に止めたときは、予約の扱い（settle の既定）に任せる
      let stopped = usage.map {
        TokenUsage(inputTokens: partialInput($0), outputTokens: $0.outputTokens)
      }
      return await budget.guard.settle(reservation, actualUsage: stopped)
    case .failed, .timedOut:
      // 出力がどこまで課金されたか分からない。入力は届いた使用量、出力は見込み以上で数える
      let conservative = usage.map {
        TokenUsage(
          inputTokens: partialInput($0),
          outputTokens: max($0.outputTokens, budget.expectedUsage.outputTokens))
      }
      return await budget.guard.settle(reservation, actualUsage: conservative)
    }
  }

  /// 送った後の終わり方
  enum Ending: Sendable {
    case finished(TokenUsage?)
    case failed(AIStreamFailure)
    /// 時間切れ（最初の断片まで・全体）
    case timedOut
    /// 呼び出し元が止めた
    case stopped

    /// 呼び出し元へ返す終わりの出来事。止めたときは返さない
    var event: AIStreamEvent? {
      switch self {
      case .finished(let usage): .finished(usage)
      case .failed(let failure): .failed(failure)
      case .timedOut: .failed(.provider(.timeout))
      case .stopped: nil
      }
    }

    /// 統計に記録する送信の失敗。最後まで届いたら `nil`
    var reportedFailure: AIProviderError? {
      switch self {
      case .finished: nil
      case .failed(.provider(let error)): error
      // 打ち切り・拒否は応答を受け取れたが使えないもの。統計では検証の失敗と同じく応答の解釈の失敗に寄せる
      case .failed: .invalidResponse
      case .timedOut: .timeout
      case .stopped: .cancelled
      }
    }

    /// ログに出す終わり方（case 名だけ）
    var logLabel: String {
      switch self {
      case .finished: "finished"
      case .failed(let failure): "failed(\(AILog.label(failure)))"
      case .timedOut: "timedOut"
      case .stopped: "stopped"
      }
    }

    func reportedUsage(_ usage: TokenUsage?) -> TokenUsage? {
      if case .finished(let finalUsage) = self { return finalUsage ?? usage }
      return usage
    }
  }
}

/// 受け取りの進み具合。受け取る Task と時間切れを見張る Task で共有する
private final class StreamProgress: Sendable {
  private struct State {
    var firstChunkAt: ContinuousClock.Instant?
    var usage: TokenUsage?
  }

  /// 送り始めた時刻（ログに出す経過時間の起点）
  let startedAt: ContinuousClock.Instant
  private let state = Mutex(State())

  init(startedAt: ContinuousClock.Instant) {
    self.startedAt = startedAt
  }

  var hasFirstChunk: Bool { state.withLock { $0.firstChunkAt != nil } }
  /// 最初の本文の断片が届いた時刻
  var firstChunkAt: ContinuousClock.Instant? { state.withLock { $0.firstChunkAt } }
  var usage: TokenUsage? { state.withLock { $0.usage } }

  func markFirstChunk() {
    state.withLock { if $0.firstChunkAt == nil { $0.firstChunkAt = .now } }
  }

  func update(_ usage: TokenUsage) {
    state.withLock { $0.usage = usage }
  }
}

/// `AIStreamingSender.Timeouts` の不正な値
public enum AIStreamingSenderError: Error, Hashable, Sendable {
  case nonPositiveTimeout
  case firstChunkLongerThanTotal
}

extension CloudTransmission {
  /// 送信先のクラウド AI。クラウド STT は `nil`
  var cloudAIProvider: CloudAIProviderKind? {
    switch self {
    case .textRefinement(let provider), .editSelection(let provider), .compose(let provider),
      .translation(let provider), .ask(let provider):
      provider
    case .speechRecognition:
      nil
    }
  }
}
