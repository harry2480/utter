import Foundation
import UtterCore

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Claude の Messages API のストリーミング応答（Server-Sent Events）を届いた順に読む（#436）。
///
/// 同意・機密入力・予算は確かめない（`AIStreamingSender` で確かめる）。1回だけ送り、失敗しても送り直さない（AI-04）。
extension ClaudeProvider: AIStreamingProvider {
  public func stream(_ request: AIMessagesRequest) -> StoppableAsyncStream<AIStreamEvent> {
    StoppableAsyncStream(
      AsyncStream { continuation in
        let task = Task {
          let ending = await receive(request) { continuation.yield($0) }
          if !Task.isCancelled {
            continuation.yield(ending)
          }
          continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
      })
  }

  /// 送って読み、途中の出来事を `yield` へ渡す。終わりの出来事（`finished`・`failed`）を返す
  private func receive(
    _ request: AIMessagesRequest, yield: (AIStreamEvent) -> Void
  ) async -> AIStreamEvent {
    if Task.isCancelled {
      return .failed(.provider(.cancelled))
    }
    let urlRequest: URLRequest
    do throws(AIProviderError) {
      urlRequest = try makeURLRequest(
        MessagesRequest(
          model: configuration.model,
          maxTokens: request.maxTokens ?? configuration.maxTokens,
          system: request.system,
          messages: request.messages.map { .init(role: $0.role.rawValue, content: $0.content) },
          outputConfig: configuration.effort.map { .init(effort: $0) },
          thinking: .lightest(model: configuration.model, effort: configuration.effort),
          stream: true, tools: request.webFetch.map { [WebFetchTool($0)] }),
        apiKey: try resolveAPIKey())
    } catch {
      return .failed(.provider(error))
    }
    do throws(AIProviderError) {
      return try await receive(
        urlRequest, readsPage: request.webFetch != nil,
        pageTokenLimit: request.webFetch?.maxContentTokens, over: streamingTransport, yield: yield)
    } catch {
      return .failed(.provider(error))
    }
  }

  /// 送信部の型を開いて送り、ストリームを読む
  private func receive<Transport: HTTPStreamingTransport>(
    _ request: URLRequest, readsPage: Bool, pageTokenLimit: Int? = nil, over transport: Transport,
    yield: (AIStreamEvent) -> Void
  ) async throws(AIProviderError) -> AIStreamEvent {
    let bytes: Transport.Bytes
    let response: HTTPURLResponse
    do {
      (bytes, response) = try await transport.bytes(for: request)
    } catch {
      if Task.isCancelled { throw .cancelled }
      throw AIProviderError(transportError: error)
    }
    var lines = LineReader(
      bytes.makeAsyncIterator(), byteLimit: configuration.maxStreamResponseBytes)

    guard (200..<300).contains(response.statusCode) else {
      // エラー本文が上限を超えたり途中で切れたりしても、HTTP ステータスで対応づける
      let body = try? await lines.readAll()
      let type = body.flatMap { try? JSONDecoder().decode(ErrorResponse.self, from: $0) }?.error
        .type
      AILog.httpFailure("claude", status: response.statusCode, code: type)
      throw Self.mapStatus(response.statusCode, errorType: type)
    }
    let contentType = response.value(forHTTPHeaderField: "content-type")?.lowercased() ?? ""
    guard contentType.hasPrefix("text/event-stream") else {
      AILog.response.notice("Claude の応答がストリームの形ではありませんでした")
      throw .invalidResponse
    }

    var stream = MessagesStream(readsPage: readsPage, pageTokenLimit: pageTokenLimit)
    // 途中で失敗したときも、どこまで進んでいたか（ページを読めたか・使用量）を残す
    func logFailure(_ reason: String) {
      AILog.response.notice(
        "Claude の応答が途中で失敗しました: 理由=\(reason, privacy: .public) \(stream.logSummary, privacy: .public)"
      )
    }
    while true {
      if Task.isCancelled { throw .cancelled }
      let line: Data?
      do {
        line = try await lines.next()
      } catch {
        switch error {
        case .exceeded:
          // 受信量の上限を超えた。残りは受信しない
          logFailure("受信量の上限")
          throw .invalidResponse
        case .transport(let error):
          if Task.isCancelled { throw .cancelled }
          logFailure("通信")
          throw AIProviderError(transportError: error)
        }
      }
      guard let line else {
        // `message_stop` が届く前に切れた
        logFailure("終わりの前に切れた")
        throw .networkUnavailable
      }
      let step: MessagesStream.Step?
      do throws(AIProviderError) {
        step = try stream.consume(line)
      } catch {
        logFailure("出来事 \(AILog.label(error))")
        throw error
      }
      switch step {
      case .none:
        continue
      case .event(let event):
        if Task.isCancelled { throw .cancelled }
        yield(event)
      case .ending(let event):
        AILog.response.notice("Claude の応答が終わりました: \(stream.logSummary, privacy: .public)")
        return event
      }
    }
  }
}

extension ClaudeProvider {
  /// Messages API のストリーム（Server-Sent Events）の `data:` 行を順に解釈する（#436）。
  ///
  /// 各出来事は1行の `data:` に JSON で届く。`event:` 行・空行・コメントは読み飛ばす。
  /// 本文の断片（`text_delta`）だけを返し、ほかの種類の断片（考えの過程など）は返さない。
  struct MessagesStream {
    enum Step: Hashable {
      /// 途中の出来事
      case event(AIStreamEvent)
      /// 終わりの出来事（`finished`・`failed`）
      case ending(AIStreamEvent)
    }

    /// ページを読ませた送信か（URL 翻訳, TRN-19）。読めなかったら、応答の本文は使わずに失敗にする
    let readsPage: Bool
    /// 読ませたページの結果。読みに行っていなければ `nil`
    private var fetch: FetchOutcome?
    /// ページを読んだ後に始まった本文の区切り（text ブロック）の数
    private var textBlocks = 0
    /// 使わずに捨てた本文（ページを読む前・読めなかった後）の文字数（ログ用。本文は持たない）
    private var droppedCharacters = 0
    /// ページを読めなかったときに届いた、送信先のエラーの種類（ログ用）
    private var fetchErrorCode: String?
    /// ストリームの途中で届いたエラーの種類（ログ用。overloaded_error など）
    private var streamErrorType: String?
    /// 形を読めずに読み飛ばした区切りの始まり（content_block_start）の数（ログ用）
    private var unreadableBlocks = 0
    /// ページを読む道具の結果の区切りの数（ログ用）
    private var fetchResultBlocks = 0

    enum FetchOutcome: Hashable {
      case fetched
      case failed(AIWebFetchFailure)
    }

    /// 読ませたページの本文の上限（トークン）。読んだ本文の見積もりがこの 9 割に届いたら、後ろが切れたとみなす
    let pageTokenLimit: Int?
    /// 読んだ本文の見積もりのトークン数（ログ用。本文は持たない）
    private var pageTokenEstimate: Int?

    init(readsPage: Bool = false, pageTokenLimit: Int? = nil) {
      self.readsPage = readsPage
      self.pageTokenLimit = pageTokenLimit
    }

    /// 本文のトークン数の見積もり。ASCII（英数字・記号・空白）は 4 文字で 1 トークン、ほかの文字（日本語など）は
    /// 1 文字で 1 トークンとする（英文の空白・記号を 1 トークンと数えると、英文を多く見積もりすぎる）
    static func estimatedTokens(_ text: String) -> Int {
      var ascii = 0
      var other = 0
      for scalar in text.unicodeScalars {
        if scalar.isASCII { ascii += 1 } else { other += 1 }
      }
      return ascii / 4 + other
    }

    /// `message_start` を受け取ったか。Claude の出来事の列は必ず `message_start` で始まる
    private var started = false
    private var inputTokens: Int?
    private var outputTokens: Int?
    private var stopReason: String?

    /// ここまでに分かった使用量
    var usage: TokenUsage? {
      guard let inputTokens, let outputTokens else { return nil }
      return TokenUsage(inputTokens: inputTokens, outputTokens: outputTokens)
    }

    /// 1行を解釈する。返す出来事がなければ `nil`
    mutating func consume(_ line: Data) throws(AIProviderError) -> Step? {
      let prefix = Data("data:".utf8)
      guard line.starts(with: prefix) else {
        return nil
      }
      let payload = line.dropFirst(prefix.count)
      // 種類だけを先に読み、扱う出来事のときだけ中身を読む。途中経過の出来事の形が変わっても失敗にしない
      guard let type = try? JSONDecoder().decode(ClaudeStreamEvent.self, from: payload).type else {
        throw .invalidResponse
      }
      switch type {
      case "message_start":
        // 2回目の開始は形の崩れとして扱う
        guard !started else { throw .invalidResponse }
        started = true
        let usage = try Self.decode(MessageStart.self, from: payload).message.usage
        inputTokens = usage.inputTokens
        outputTokens = usage.outputTokens ?? 0
        return self.usage.map { .event(.usage($0)) }
      case "content_block_delta", "message_delta", "message_stop":
        // 開始より前の本文・終わりは、不完全な応答として成功にしない
        guard started else { throw .invalidResponse }
        return try consumeStarted(type, payload: payload)
      case "content_block_start" where readsPage:
        guard started else { throw .invalidResponse }
        return consumeBlockStart(payload)
      case "error":
        let type = (try? JSONDecoder().decode(ErrorResponse.self, from: payload))?.error.type
        streamErrorType = type
        throw ClaudeProvider.mapStreamErrorType(type)
      default:
        // ping・content_block_start・content_block_stop などの途中経過
        return nil
      }
    }

    /// 開始の後の本文・使用量・終わりを解釈する
    private mutating func consumeStarted(_ type: String, payload: Data) throws(AIProviderError)
      -> Step?
    {
      switch type {
      case "content_block_delta":
        let delta = try Self.decode(ContentBlockDelta.self, from: payload).delta
        // 本文以外の delta（thinking など）は読み飛ばす
        guard delta.type == "text_delta" else { return nil }
        // text_delta なのに本文がないのは形の崩れとして、成功にしない
        guard let text = delta.text else { throw .invalidResponse }
        // ページを読む前の本文（前置き・先走って書いた区切りの行）と、読めなかった後の本文（推測・断りの文）は、
        // 訳案として画面に流さず、解析にも使わない（TRN-19）
        if readsPage, fetch != .fetched {
          droppedCharacters += text.count
          return nil
        }
        return text.isEmpty ? nil : .event(.text(text))
      case "message_delta":
        let event = try Self.decode(MessageDelta.self, from: payload)
        if let reason = event.delta.stopReason {
          stopReason = reason
        }
        if let input = event.usage?.inputTokens {
          inputTokens = input
        }
        if let output = event.usage?.outputTokens {
          outputTokens = output
        }
        return self.usage.map { .event(.usage($0)) }
      case "message_stop":
        return .ending(ending)
      default:
        return nil
      }
    }

    /// ページを読んだ結果の区切り（`web_fetch_tool_result`）を読む。ページの本文は読まない。
    /// 1回でも読めていれば読めたとする（`max_uses` は 1 のため、ふつうは1回だけ）。
    /// 読んだ後の本文の区切りが2つ以上に分かれたときは、2つ目以降の前に改行を返し、区切りの行が行の先頭から始まるようにする。
    /// 読む前の本文の区切りは使わないため数えない
    private mutating func consumeBlockStart(_ payload: Data) -> Step? {
      guard
        let block = try? JSONDecoder().decode(ContentBlockStart.self, from: payload).contentBlock
      else {
        unreadableBlocks += 1
        return nil
      }
      if block.type == "text" {
        guard fetch == .fetched else { return nil }
        defer { textBlocks += 1 }
        return textBlocks > 0 ? .event(.text("\n")) : nil
      }
      guard block.type == "web_fetch_tool_result" else { return nil }
      fetchResultBlocks += 1
      // 読めたと分かる形（web_fetch_result）のときだけ読めたとする。形が違う・中身がないときは読めなかった側に倒す
      // （読めなかったときの推測の本文を使わない）
      switch block.content?.type {
      case "web_fetch_result":
        fetch = .fetched
        if let data = block.content?.content?.source?.data,
          block.content?.content?.source?.type == "text"
        {
          let estimate = Self.estimatedTokens(data)
          pageTokenEstimate = estimate
          if let limit = pageTokenLimit, estimate * 10 >= limit * 9 {
            return .event(.pageContentLimited)
          }
        }
      case "web_fetch_tool_result_error":
        if fetch != .fetched {
          fetch = .failed(AIWebFetchFailure(errorCode: block.content?.errorCode))
          fetchErrorCode = block.content?.errorCode
        }
      default:
        if fetch != .fetched { fetch = .failed(.unavailable) }
      }
      // ページを読んだ結果が届いたことを、応答が進んでいる印として返す。読む前の本文は捨てるため、これがないと
      // ページの取得と読んだ後の書き始めの両方を「最初の断片まで」の上限で待つことになる。空の本文は表示にも解析にも影響しない
      return .event(.text(""))
    }

    /// ログに出す応答の終わりの要約。終わり方・ページを読んだ結果・捨てた本文の文字数・使用量だけで、本文は出さない
    var logSummary: String {
      var parts = ["終わり方=\(AILog.token(stopReason, known: AILog.knownStopReasons))"]
      if let streamErrorType { parts.append("ストリームのエラー=\(AILog.token(streamErrorType))") }
      if readsPage {
        let page =
          switch fetch {
          case .fetched?: "読めた"
          case .failed(let failure)?:
            "読めなかった(\(failure), \(AILog.token(fetchErrorCode, known: AILog.knownWebFetchErrorCodes)))"
          case nil: "読みに行かなかった"
          }
        parts.append("ページ=\(page)")
        parts.append("結果の区切り=\(fetchResultBlocks)")
        if let pageTokenEstimate { parts.append("読んだ本文の見積もり=\(pageTokenEstimate)トークン") }
        if unreadableBlocks > 0 { parts.append("読めなかった区切り=\(unreadableBlocks)") }
        parts.append("本文の区切り=\(textBlocks)")
        parts.append("使わなかった本文=\(droppedCharacters)文字")
      }
      parts.append("入力=\(inputTokens ?? -1) 出力=\(outputTokens ?? -1)")
      return parts.joined(separator: " ")
    }

    /// `message_stop` が届いたときの終わりの出来事
    private var ending: AIStreamEvent {
      switch stopReason {
      case "end_turn", "stop_sequence":
        // ページを読めなかったときの本文（読めなかった説明など）は使わない
        if readsPage, fetch != .fetched {
          if case .failed(let failure) = fetch { return .failed(.pageUnavailable(failure)) }
          return .failed(.pageUnavailable(.notFetched))
        }
        return .finished(usage)
      case "max_tokens":
        return .failed(.truncated)
      case "refusal":
        return .failed(.refused)
      default:
        // 道具の呼び出し・一時停止（pause_turn）など、この送信では扱わない終わり方。続きを送り直さない（AI-04）
        return .failed(.provider(.invalidResponse))
      }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data)
      throws(AIProviderError) -> T
    {
      guard let value = try? JSONDecoder().decode(type, from: data) else {
        throw .invalidResponse
      }
      return value
    }
  }

  /// ストリームの途中で届いた失敗（`error` の出来事）の type を対応づける（AI-06）。
  ///
  /// 受け付けられて生成が始まったあとの失敗は課金されている可能性があるため、利用枠・認証の type でも
  /// `.quotaExceeded`・`.authenticationExpired` にしない（予算の予約を取り消してしまうため）。
  /// 見込み費用で記録される `.networkUnavailable`・`.invalidResponse` に寄せる（AI-04, AI-05）
  static func mapStreamErrorType(_ type: String?) -> AIProviderError {
    switch type {
    case "overloaded_error", "api_error":
      .networkUnavailable
    default:
      .invalidResponse
    }
  }
}

// MARK: - ストリームの出来事の形

private struct ClaudeStreamEvent: Decodable {
  let type: String
}

private struct StreamUsage: Decodable {
  let inputTokens: Int?
  let outputTokens: Int?

  enum CodingKeys: String, CodingKey {
    case inputTokens = "input_tokens"
    case outputTokens = "output_tokens"
  }
}

private struct MessageStart: Decodable {
  struct Message: Decodable {
    let usage: StartUsage
  }

  struct StartUsage: Decodable {
    let inputTokens: Int
    let outputTokens: Int?

    enum CodingKeys: String, CodingKey {
      case inputTokens = "input_tokens"
      case outputTokens = "output_tokens"
    }
  }

  let message: Message
}

private struct ContentBlockStart: Decodable {
  struct Block: Decodable {
    struct Content: Decodable {
      /// 読んだ本文（`document`）。長さを見積もるためだけに読み、ログや表示には使わない
      struct Document: Decodable {
        struct Source: Decodable {
          let type: String?
          let data: String?
        }

        let source: Source?
      }

      let type: String?
      let errorCode: String?
      let content: Document?

      enum CodingKeys: String, CodingKey {
        case type
        case errorCode = "error_code"
        case content
      }

      // 本文の欄は長さの見積もりにだけ使うため、形が違っても区切り全体は読めたものとする（読めたかの判定を壊さない）
      init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        errorCode = try container.decodeIfPresent(String.self, forKey: .errorCode)
        content = try? container.decodeIfPresent(Document.self, forKey: .content)
      }
    }

    let type: String
    let content: Content?

    enum CodingKeys: String, CodingKey {
      case type
      case content
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      type = try container.decode(String.self, forKey: .type)
      // 中身の形が崩れていても区切り自体は読む（取得結果が届いたことを、読めなかった側として数えるため）
      content = try? container.decodeIfPresent(Content.self, forKey: .content)
    }
  }

  let contentBlock: Block

  enum CodingKeys: String, CodingKey {
    case contentBlock = "content_block"
  }
}

private struct ContentBlockDelta: Decodable {
  struct Delta: Decodable {
    let type: String
    let text: String?
  }

  let delta: Delta
}

private struct MessageDelta: Decodable {
  struct Delta: Decodable {
    let stopReason: String?

    enum CodingKeys: String, CodingKey {
      case stopReason = "stop_reason"
    }
  }

  let delta: Delta
  let usage: StreamUsage?
}
