import Synchronization
import UtterCore

/// 翻訳の出来事（TRN-03, #439）。`finished` か `failed` で終わる
public enum TranslationEvent: Hashable, Sendable {
  /// 途中の訳案。届くたびに、それまでに届いた全体を返す
  case partial(TranslationDraft)
  /// 全体が届いて検証した結果
  case finished(TranslationResult)
  case failed(TranslationFailure)
}

/// 翻訳できなかった理由（TRN-08）。本文は持たない
public enum TranslationFailure: Error, Hashable, Sendable {
  /// 送る前に分かった理由（文字数の上限など）。送っていない
  case request(TranslationRequestIssue)
  /// 送れなかった・届かなかった（同意なし・機密入力・予算・通信・打ち切り・拒否など）
  case stream(AIStreamFailure)
  /// 届いたが訳案として使えない
  case validation(TranslationValidationFailure)
}

/// 翻訳を1回送り、訳案を届いた順に返す（本番は `TranslationRouter`、テストは `StubTranslationSender`）
public protocol TranslationSending: Sendable {
  /// - Parameters:
  ///   - consent: 最新の同意状態。翻訳の同意（`.translation`）がなければ送らない（AC-06）。予約の前と送る直前に呼ぶ
  ///   - budget: 予算上限の設定（AI-04, AI-05）。`nil` なら予約しない
  ///   - sensitivity: 選択を読んだ入力欄と前面のアプリで判定し直した結果。送る前と送る直前に呼ぶ（7章）
  ///   - didSend: 送って予約を確定した後に1回だけ呼ぶ（統計の記録, AI-08）。送らなかったときは呼ばない
  ///   - didFinish: 送った・送らなかったにかかわらず、送信の処理（予約の確定と `didSend`）を終えた後に1回だけ呼ぶ。
  ///     読む側が並びを止めた後にも呼ぶ
  func translate(
    _ request: TranslationRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void,
    didFinish: @escaping @Sendable () -> Void
  ) -> StoppableAsyncStream<TranslationEvent>
}

/// 翻訳の送信経路（TRN-03・06・07, #439）。
///
/// 最初の翻訳・追い調整・戻し訳・言語の切り替えのどれも、`translate` の1回で Claude へ1回だけ送る。
/// - 文字数の上限などを先に確かめ、送れない依頼は送らない
/// - 同意（翻訳の同意だけ。整形・Edit・質問の同意では送らない）・機密・予算は `AIStreamingSender` が送る前と送る直前に確かめる
/// - 訳案は届いた順に `partial` で返し、全体が届いてから検証して `finished` か `failed` を返す
/// - 失敗しても自動で送り直さず、別の送信先へ切り替えない（AI-04）。読む側が並びを捨てると通信を止める
/// - 原文・訳案はログ・エラーに出さない（TRN-11）
public struct TranslationRouter: TranslationSending {
  public let sender: AIStreamingSender
  public let builder: TranslationPromptBuilder
  public let validator: TranslationValidator

  public init(
    sender: AIStreamingSender, builder: TranslationPromptBuilder = TranslationPromptBuilder(),
    validator: TranslationValidator = TranslationValidator()
  ) {
    self.sender = sender
    self.builder = builder
    self.validator = validator
  }

  public func translate(
    _ request: TranslationRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void = { _ in },
    didFinish: @escaping @Sendable () -> Void = {}
  ) -> StoppableAsyncStream<TranslationEvent> {
    let sender = sender
    let builder = builder
    let validator = validator
    // 途中の訳案はその時点までの全文を持つため、読む側が遅れても最新の1つだけを残す。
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
          let (messages, nonce) = builder.messages(request)
          var parser = TranslationStreamParser(nonce: nonce)
          var lastDraft: TranslationDraft?
          var lastUsage: TokenUsage?
          // URL 翻訳で、ページの本文を読める上限まで読んだ（後ろが切れた見込み）
          var pageContentLimited = false
          let events = sender.send(
            messages, as: request.transmission, consent: consent, budget: budget,
            sensitivity: sensitivity, didSend: didSend, didFinish: didFinish)
          for await event in events {
            switch event {
            case .pageContentLimited:
              pageContentLimited = true
              AILog.response.notice("ページの本文が読める上限に届いたため、後ろが切れた見込みです")
            case .text(let text):
              parser.append(text)
              if !Self.parsesPartial(after: text, for: request) { continue }
              var draft = Self.parse(parser, final: false, for: request).draft
              // 会話への返信は返信だけを出す（求めていない解説は途中でも出さない）
              if request.kind.isConversationReply {
                draft = TranslationDraft(
                  candidates: draft.candidates, inProgress: draft.inProgress, note: nil,
                  backTranslation: draft.backTranslation, plain: draft.plain)
              }
              if Self.announces(draft, after: lastDraft) {
                lastDraft = draft
                continuation.yield(.partial(draft))
              }
            case .usage(let usage):
              lastUsage = usage
            case .finished(let usage):
              let parsed = Self.parse(parser, final: true, for: request)
              if let failure = validator.validate(parsed, for: request) {
                Self.logRejected(failure, parser: parser, request: request)
                continuation.yield(.failed(.validation(failure)))
              } else {
                var result = Self.result(parsed, for: request, usage: usage, validator: validator)
                if Self.isPageReply(parser, for: request) {
                  // 区切りの行を一度も書かなかった。訳ではなく返事として出す（本文の文字数だけを残す）
                  AILog.response.notice(
                    "ページの訳の区切りの行がなかったため、返事として出します: 続き=\(request.pageContinuation != nil, privacy: .public) 本文=\(parser.buffer.count, privacy: .public)文字"
                  )
                  result = result.replacingNote(TranslationPageLimits.replyNote)
                } else if pageContentLimited {
                  result = result.replacingNote(
                    Self.joinedNotes(result.note, TranslationPageLimits.contentLimitedNote))
                }
                continuation.yield(.finished(result))
              }
              return
            case .failed(.truncated) where request.kind == .readPage:
              // URL 翻訳（TRN-19）の全文訳が応答の上限に達した。届いた分を途中までの訳として出す
              // 書きかけの区切りの行は本文に入れない
              let parsed = parser.parseTruncated().pageSummary(
                final: true, continues: request.pageContinuation != nil)
              // 区切りのない返事は、途中までの訳として出さない
              guard !Self.isPageReply(parser, for: request),
                let text = parsed.text(of: .tone(.natural)), !text.isEmpty
              else {
                continuation.yield(.failed(.stream(.truncated)))
                return
              }
              AILog.response.notice("ページの訳が応答の上限で切れました: 届いた分=\(text.count, privacy: .public)文字")
              continuation.yield(
                .finished(
                  TranslationResult(
                    candidates: [TranslationCandidate(tone: .natural, text: text)],
                    note: Self.joinedNotes(
                      TranslationPageLimits.truncatedNote,
                      pageContentLimited ? TranslationPageLimits.contentLimitedNote : nil),
                    backTranslation: nil, usage: lastUsage, isTruncated: true)))
              return
            case .failed(.truncated)
            where Self.salvagesTruncation(parser, for: request):
              // 訳案・解説は届き終え、最後のヨミガナ・キーフレーズ（その区切りの行を含む）の途中で打ち切られた。
              // 訳案は捨てずに、読めたキーフレーズと届き終えたヨミガナだけを使う（TRN-15・16）。書きかけのヨミガナと
              // 書きかけの区切りの行は使わない
              // 次の区切りの行の書き始めで打ち切られたときは、その前の区切りの本文は届き終えている
              let unfinished =
                parser.endsInMarkerStart() ? nil : parser.parse(final: false).inProgress
              let parsed = Self.recovered(parser.parseTruncated(), for: request)
              if let failure = validator.validate(parsed, for: request) {
                Self.logRejected(failure, parser: parser, request: request)
                continuation.yield(.failed(.validation(failure)))
              } else {
                continuation.yield(
                  .finished(
                    Self.result(
                      parsed, for: request, usage: lastUsage, validator: validator,
                      unfinished: unfinished)))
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

  /// 届いた断片の後に途中の訳案を作るか。全文訳（TRN-19）は長いため、届くたびに全体を分け直さず、
  /// 行が書き終わったとき（CR・LF のどちらでも）だけ作る
  static func parsesPartial(after text: String, for request: TranslationRequest) -> Bool {
    request.kind != .readPage || text.contains(where: \.isNewline)
  }

  /// 途中の訳案を知らせるか。前に出した途中の訳案がある間は、空になったこと（区切りの後の書き直し）も知らせて消す
  static func announces(_ draft: TranslationDraft, after last: TranslationDraft?) -> Bool {
    draft != last && (!draft.isEmpty || last != nil)
  }

  /// 届いた分を分ける。URL 翻訳（TRN-19）では、区切りの行の書き忘れ・重複があっても訳を使えるようにそろえる
  static func parse(_ parser: TranslationStreamParser, final: Bool, for request: TranslationRequest)
    -> ParsedTranslation
  {
    let parsed = parser.parse(final: final)
    guard request.kind == .readPage else {
      return final ? recovered(parsed, for: request) : parsed
    }
    let summary = TranslationSection.tone(.natural)
    let markers = parsed.sections.filter { $0.section == summary }.count
    if final, markers != 1 {
      // 区切りの行の書き忘れ・重複を補った。次に使えなかったときに形を追えるよう残す
      AILog.response.notice(
        "ページの訳の区切りの行を補いました: 訳の区切り=\(markers, privacy: .public)回 \(parsed.logShape, privacy: .public)"
      )
    }
    return parsed.pageSummary(final: final, continues: request.pageContinuation != nil)
  }

  /// 訳案の区切りの行だけを書き忘れた応答なら補う。補ったことは、形だけを残す（本文は出さない）
  static func recovered(_ parsed: ParsedTranslation, for request: TranslationRequest)
    -> ParsedTranslation
  {
    guard let recovered = parsed.recoveringMissingMarker(for: request) else { return parsed }
    AILog.response.notice(
      "訳案の区切りの行を補いました: 種類=\(request.kind.logName, privacy: .public) \(parsed.logShape, privacy: .public)"
    )
    return recovered
  }

  /// URL 翻訳で、訳の区切りに本文を書かず、題名の行からも書き始めなかった応答か（全文訳を断った・聞き返したなど）
  static func isPageReply(_ parser: TranslationStreamParser, for request: TranslationRequest)
    -> Bool
  {
    guard request.kind == .readPage else { return false }
    let parsed = parser.parse(final: true)
    // 空の区切りの行だけでは訳とみなさない（区切りを書いた直後に切れた前置きを訳にしない）
    let hasTranslation = parsed.sections.contains {
      $0.section == .tone(.natural) && !$0.text.isEmpty
    }
    guard !hasTranslation else { return false }
    // 続きを訳すときは、続きがなければ区切りの行だけを書く。それは返事ではなく、空の続き
    if request.pageContinuation != nil,
      parsed.sections.contains(where: { $0.section == .tone(.natural) })
    {
      return false
    }
    // 区切りの行を書き忘れても、題名の行（「# 」）から書いた応答は訳として扱う
    return !TranslationStreamParser.trimmed(parsed.leading).hasPrefix("# ")
  }

  /// 注記を改行でつなぐ（どちらかがなければもう片方だけ）
  static func joinedNotes(_ first: String?, _ second: String?) -> String? {
    let notes = [first, second].compactMap { $0 }.filter { !$0.isEmpty }
    return notes.isEmpty ? nil : notes.joined(separator: "\n")
  }

  /// 使えなかった応答の理由と形を残す（本文は出さない）
  static func logRejected(
    _ failure: TranslationValidationFailure, parser: TranslationStreamParser,
    request: TranslationRequest
  ) {
    AILog.response.notice(
      "翻訳の応答を使えませんでした: 種類=\(request.kind.logName, privacy: .public) 理由=\(AILog.label(failure), privacy: .public) \(parser.parse(final: true).logShape, privacy: .public) 全体=\(parser.buffer.count, privacy: .public)文字"
    )
  }

  static func result(
    _ parsed: ParsedTranslation, for request: TranslationRequest, usage: TokenUsage?,
    validator: TranslationValidator, unfinished: TranslationSection? = nil
  ) -> TranslationResult {
    switch request.kind {
    case .translate, .adjust, .readPage, .proofread, .conversation, .conversationReply:
      TranslationResult(
        candidates: request.tones.compactMap { tone in
          parsed.text(of: .tone(tone)).map { TranslationCandidate(tone: tone, text: $0) }
        },
        // 会話への返信は返信だけを返す（解説は求めないため、返ってきても使わない）
        note: request.kind.isConversationReply
          ? nil : parsed.text(of: .note).flatMap { $0.isEmpty ? nil : $0 },
        backTranslation: nil,
        keyPhrases: validator.keyPhrases(parsed, for: request),
        readings: validator.readings(parsed, for: request, unfinished: unfinished), usage: usage)
    case .backTranslate:
      TranslationResult(
        candidates: [], note: nil, backTranslation: parsed.text(of: .backTranslation),
        usage: usage)
    case .simplify:
      TranslationResult(
        candidates: [], note: nil, backTranslation: nil, plain: parsed.text(of: .plain),
        usage: usage)
    }
  }
}

extension TranslationRequest {
  /// この区切りの途中で打ち切られても、訳案を使えるか。求めたヨミガナ・キーフレーズの途中だけ（TRN-15・16）
  func allowsTruncation(in section: TranslationSection?) -> Bool {
    switch section {
    case .keyPhrases?: includesKeyPhrases
    case .reading?: includesReadings
    case .tone?, .note?, .backTranslation?, .plain?, nil: false
    }
  }
}

extension TranslationDraft {
  var isEmpty: Bool {
    candidates.allSatisfy(\.text.isEmpty) && (note ?? "").isEmpty && (backTranslation ?? "").isEmpty
      && (plain ?? "").isEmpty
  }
}

/// テスト用の翻訳の送信。決めた出来事を返し、受け取った依頼を記録する。ネットワークに出ず、同意も確かめない
/// （同意・機密・予算の確認は `TranslationRouter` のテストで確かめる）
public final class StubTranslationSender: TranslationSending {
  private let events: @Sendable (TranslationRequest) -> [TranslationEvent]
  private let received = Mutex<[TranslationRequest]>([])

  public init(events: @escaping @Sendable (TranslationRequest) -> [TranslationEvent]) {
    self.events = events
  }

  public convenience init(_ events: [TranslationEvent]) {
    self.init { _ in events }
  }

  /// 受け取った依頼（呼び出し順）
  public var receivedRequests: [TranslationRequest] {
    received.withLock { $0 }
  }

  public func translate(
    _ request: TranslationRequest,
    consent: @escaping @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision,
    didSend: @escaping @Sendable (CloudSendReport) -> Void,
    didFinish: @escaping @Sendable () -> Void = {}
  ) -> StoppableAsyncStream<TranslationEvent> {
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

extension TranslationRouter {
  /// 打ち切られても訳案を使えるか（TRN-15・16）。求めたヨミガナ・キーフレーズの中に入っていたとき、
  /// またはそれらの区切りの行（その書き始め）で打ち切られ、訳案・解説の区切りがすべてそろっているとき。
  /// 訳案の途中なら `false`（打ち切りの失敗のままにする）
  static func salvagesTruncation(_ parser: TranslationStreamParser, for request: TranslationRequest)
    -> Bool
  {
    let parsed = parser.parse(final: false)
    if request.allowsTruncation(in: parsed.inProgress) { return true }
    guard request.includesKeyPhrases || request.includesReadings, parser.endsInMarkerStart()
    else { return false }
    let received = Set(parsed.sections.map(\.section))
    return request.expectedSections.filter { !request.allowsTruncation(in: $0) }
      .allSatisfy(received.contains)
  }
}
