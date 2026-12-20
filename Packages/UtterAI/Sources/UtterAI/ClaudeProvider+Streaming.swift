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
          stream: true),
        apiKey: try resolveAPIKey())
    } catch {
      return .failed(.provider(error))
    }
    do throws(AIProviderError) {
      return try await receive(urlRequest, over: streamingTransport, yield: yield)
    } catch {
      return .failed(.provider(error))
    }
  }

  /// 送信部の型を開いて送り、ストリームを読む
  private func receive<Transport: HTTPStreamingTransport>(
    _ request: URLRequest, over transport: Transport, yield: (AIStreamEvent) -> Void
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

    var stream = MessagesStream()
    while true {
      if Task.isCancelled { throw .cancelled }
      let line: Data?
      do {
        line = try await lines.next()
      } catch {
        switch error {
        case .exceeded:
          // 受信量の上限を超えた。残りは受信しない
          throw .invalidResponse
        case .transport(let error):
          if Task.isCancelled { throw .cancelled }
          throw AIProviderError(transportError: error)
        }
      }
      guard let line else {
        // `message_stop` が届く前に切れた
        throw .networkUnavailable
      }
      switch try stream.consume(line) {
      case .none:
        continue
      case .event(let event):
        if Task.isCancelled { throw .cancelled }
        yield(event)
      case .ending(let event):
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
      case "error":
        let type = (try? JSONDecoder().decode(ErrorResponse.self, from: payload))?.error.type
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

    /// `message_stop` が届いたときの終わりの出来事
    private var ending: AIStreamEvent {
      switch stopReason {
      case "end_turn", "stop_sequence":
        .finished(usage)
      case "max_tokens":
        .failed(.truncated)
      case "refusal":
        .failed(.refused)
      default:
        // 道具の呼び出しなど、この送信では起きないはずの終わり方
        .failed(.provider(.invalidResponse))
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
