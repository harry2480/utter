import Foundation
import Synchronization
import Testing
import UtterCore

@testable import UtterAI

/// Claude の Messages API のストリーミング応答の読み取り（#436）。送信部は Stub で、実ネットワークに出ない
struct ClaudeStreamingTests {
  typealias StubTransport = OpenAIProviderTests.StubTransport

  // swift-format-ignore: NeverUseForceTry
  private let configuration = try! ClaudeProvider.Configuration(model: "test-model", maxTokens: 512)

  private let request = AIMessagesRequest(
    system: "訳す",
    messages: [
      .init(role: .user, content: "Good morning"), .init(role: .assistant, content: "おはよう"),
      .init(role: .user, content: "もっと丁寧に"),
    ])

  private func provider(_ transport: StubTransport) -> ClaudeProvider {
    ClaudeProvider(
      apiKey: "sk-test-secret", configuration: configuration, streamingTransport: transport)
  }

  /// SSE の本文を組み立てる
  static func sse(_ events: [String]) -> String {
    events.map { event in
      let type =
        (try? JSONDecoder().decode(TypeOnly.self, from: Data(event.utf8)).type) ?? "unknown"
      return "event: \(type)\ndata: \(event)\n\n"
    }.joined()
  }

  private struct TypeOnly: Decodable {
    let type: String
  }

  static let messageStart =
    #"{"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"test-model","stop_reason":null,"usage":{"input_tokens":25,"output_tokens":1}}}"#

  static func textDelta(_ text: String) -> String {
    #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}"#
  }

  static func messageDelta(_ stopReason: String, outputTokens: Int = 15) -> String {
    #"{"type":"message_delta","delta":{"stop_reason":"\#(stopReason)","stop_sequence":null},"usage":{"output_tokens":\#(outputTokens)}}"#
  }

  static let messageStop = #"{"type":"message_stop"}"#

  static func body(_ texts: [String], stopReason: String = "end_turn") -> String {
    sse(
      [
        messageStart,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
        #"{"type":"ping"}"#,
      ]
        + texts.map(textDelta)
        + [
          #"{"type":"content_block_stop","index":0}"#, messageDelta(stopReason), messageStop,
        ])
  }

  private func collect(_ stream: StoppableAsyncStream<AIStreamEvent>) async -> [AIStreamEvent] {
    var events: [AIStreamEvent] = []
    for await event in stream {
      events.append(event)
    }
    return events
  }

  @Test("TRN-03, ASK-05: 本文の断片・使用量・終わりを届いた順に返す")
  func streamsInOrder() async throws {
    let transport = StubTransport(
      .response(status: 200, body: Self.body(["おはよう", "ございます"])))

    let events = await collect(provider(transport).stream(request))

    #expect(
      events == [
        .usage(TokenUsage(inputTokens: 25, outputTokens: 1)), .text("おはよう"), .text("ございます"),
        .usage(TokenUsage(inputTokens: 25, outputTokens: 15)),
        .finished(TokenUsage(inputTokens: 25, outputTokens: 15)),
      ])
  }

  @Test("TRN-03, ASK-05: stream を付け、やり取りを順に、最大トークン数の指定を使って Claude の API へ1回だけ送る")
  func sendsStreamingRequest() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.body(["a"])))
    let limited = AIMessagesRequest(
      system: request.system, messages: request.messages, maxTokens: 100)

    _ = await collect(provider(transport).stream(limited))

    let sent = transport.requests.withLock { $0 }
    #expect(sent.count == 1)
    #expect(sent.first?.url?.host == "api.anthropic.com")
    #expect(sent.first?.value(forHTTPHeaderField: "x-api-key") == "sk-test-secret")
    let body = try #require(sent.first?.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["stream"] as? Bool == true)
    #expect(json["model"] as? String == "test-model")
    #expect(json["max_tokens"] as? Int == 100)
    // 書き始める前に考えさせない（最初の文字までの時間を縮める）
    #expect((json["thinking"] as? [String: String]) == ["type": "disabled"])
    #expect(json["system"] as? String == "訳す")
    let messages = try #require(json["messages"] as? [[String: String]])
    #expect(messages.map { $0["role"] } == ["user", "assistant", "user"])
    #expect(messages.map { $0["content"] } == ["Good morning", "おはよう", "もっと丁寧に"])
  }

  @Test("TRN-03, ASK-05: 最大トークン数の指定がなければ設定の値を使う")
  func usesConfiguredMaxTokens() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.body(["a"])))

    _ = await collect(provider(transport).stream(request))

    let body = try #require(transport.requests.withLock { $0.first?.httpBody })
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["max_tokens"] as? Int == 512)
  }

  @Test("AI-01: 既存の整形の送信には stream を付けない")
  func refinementDoesNotStream() throws {
    let urlRequest = try provider(StubTransport(.cancellation)).makeURLRequest(
      RefinementPrompt(system: "s", user: "u", nonce: "n"), apiKey: "k")
    let json = try #require(
      try JSONSerialization.jsonObject(with: urlRequest.httpBody ?? Data()) as? [String: Any])
    #expect(json["stream"] == nil)
  }

  @Test(
    "TRN-03, ASK-05: 打ち切り・拒否・想定外の終わり方は失敗として返し、それまでの断片と使用量は返す",
    arguments: [
      ("max_tokens", AIStreamFailure.truncated), ("refusal", .refused),
      ("tool_use", .provider(.invalidResponse)),
    ])
  func incompleteEndings(_ stopReason: String, _ expected: AIStreamFailure) async throws {
    let transport = StubTransport(
      .response(status: 200, body: Self.body(["途中まで"], stopReason: stopReason)))

    let events = await collect(provider(transport).stream(request))

    #expect(events.contains(.text("途中まで")))
    #expect(events.contains(.usage(TokenUsage(inputTokens: 25, outputTokens: 15))))
    #expect(events.last == .failed(expected))
  }

  @Test(
    "TRN-03, ASK-05: 途中で届いた失敗は、課金されない失敗に分類しない",
    arguments: [
      ("overloaded_error", AIProviderError.networkUnavailable), ("api_error", .networkUnavailable),
      ("rate_limit_error", .invalidResponse), ("authentication_error", .invalidResponse),
    ])
  func midStreamError(_ type: String, _ expected: AIProviderError) async throws {
    let error = #"{"type":"error","error":{"type":"\#(type)","message":"x"}}"#
    let transport = StubTransport(
      .response(
        status: 200, body: Self.sse([Self.messageStart, Self.textDelta("a"), error])))

    let events = await collect(provider(transport).stream(request))

    #expect(events.last == .failed(.provider(expected)))
    #expect(!expected.isUnbilled)
  }

  @Test(
    "TRN-03, ASK-05: 送る前の失敗は HTTP の状態で分類する",
    arguments: [
      (401, AIProviderError.authenticationExpired), (429, .quotaExceeded),
      (529, .networkUnavailable),
      (400, .invalidResponse),
    ])
  func httpErrors(_ status: Int, _ expected: AIProviderError) async throws {
    let transport = StubTransport(
      .response(
        status: status, body: #"{"type":"error","error":{"type":"x","message":"secret"}}"#,
        contentType: "application/json"))

    let events = await collect(provider(transport).stream(request))

    #expect(events == [.failed(.provider(expected))])
  }

  @Test("TRN-03, ASK-05: 終わりが届く前に切れた・形が読めない・SSE でない応答は失敗にする")
  func malformedStreams() async throws {
    let cut = StubTransport(
      .response(status: 200, body: Self.sse([Self.messageStart, Self.textDelta("a")])))
    #expect(
      await collect(provider(cut).stream(request)).last == .failed(.provider(.networkUnavailable)))

    let broken = StubTransport(.response(status: 200, body: "data: {not json\n\n"))
    #expect(
      await collect(provider(broken).stream(request)) == [.failed(.provider(.invalidResponse))])

    let json = StubTransport(
      .response(status: 200, body: Self.body(["a"]), contentType: "application/json"))
    #expect(await collect(provider(json).stream(request)) == [.failed(.provider(.invalidResponse))])

    let dropped = StubTransport(
      .response(status: 200, body: Self.sse([Self.messageStart]), failure: .networkConnectionLost))
    #expect(
      await collect(provider(dropped).stream(request)).last
        == .failed(.provider(.networkUnavailable)))
  }

  @Test("TRN-03, ASK-05: 本文以外の断片（考えの過程など）は返さない")
  func ignoresNonTextDeltas() async throws {
    let thinking =
      #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"内緒"}}"#
    let transport = StubTransport(
      .response(
        status: 200,
        body: Self.sse(
          [
            Self.messageStart, thinking, Self.textDelta("答え"), Self.messageDelta("end_turn"),
            Self.messageStop,
          ])))

    let events = await collect(provider(transport).stream(request))

    #expect(events.filter { if case .text = $0 { true } else { false } } == [.text("答え")])
  }

  @Test("AC-12: API キーがなければ送らない")
  func missingKeyDoesNotSend() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.body(["a"])))
    let provider = ClaudeProvider(
      apiKeyStore: StubAPIKeyStore(), configuration: configuration, streamingTransport: transport)

    let events = await collect(provider.stream(request))

    #expect(events == [.failed(.provider(.authenticationExpired))])
    #expect(transport.requests.withLock { $0.isEmpty })
  }

  @Test("TRN-03, ASK-05: 読む側が止めたら通信を止め、その後は何も返さない")
  func stopsWhenReaderStops() async throws {
    let delta = "data: " + Self.textDelta("あ") + "\n\n"
    let transport = StubTransport(.endless(delta, prefix: "data: " + Self.messageStart + "\n\n"))

    var received: [AIStreamEvent] = []
    for await event in provider(transport).stream(request) {
      received.append(event)
      if received.count == 3 { break }
    }

    #expect(
      received == [
        .usage(TokenUsage(inputTokens: 25, outputTokens: 1)), .text("あ"), .text("あ"),
      ])
    // 止めた後に受信が続かない（しばらく待っても読んだ量が増えない）
    try await Task.sleep(for: .milliseconds(100))
    let afterStop = transport.bytesRead.withLock { $0 }
    try await Task.sleep(for: .milliseconds(100))
    #expect(transport.bytesRead.withLock { $0 } == afterStop)
  }

  @Test("TRN-03, ASK-05: 受信量の上限を超えたら読むのをやめ、失敗にする")
  func stopsAtByteLimit() async throws {
    let transport = StubTransport(.endless(#"data: {"type":"ping"}"# + "\n\n"))
    let limited = ClaudeProvider(
      apiKey: "sk-test-secret",
      configuration: try ClaudeProvider.Configuration(model: "m", maxStreamResponseBytes: 1000),
      streamingTransport: transport)

    let events = await collect(limited.stream(request))

    #expect(events == [.failed(.provider(.invalidResponse))])
    #expect(transport.bytesRead.withLock { $0 } == 1001)
    #expect(
      ClaudeProvider.Configuration.defaultMaxStreamResponseBytes == 4 * 1024 * 1024)
    #expect(throws: ClaudeProviderConfigurationError.nonPositiveMaxStreamResponseBytes) {
      try ClaudeProvider.Configuration(model: "m", maxStreamResponseBytes: 0)
    }
  }

  @Test("AI-06, 7章: 本文を文字列表現・リフレクションに出さない（依頼・やり取りの1件・出来事）")
  func descriptionsHideContent() {
    #expect(!String(describing: request).contains("Good morning"))
    #expect(!String(reflecting: request).contains("Good morning"))
    #expect(!String(describing: AIStreamEvent.text("秘密の文")).contains("秘密"))
    #expect(!String(reflecting: AIStreamEvent.text("秘密の文")).contains("秘密"))
    let messages = [
      AIMessagesRequest.Message(role: .user, content: "秘密の質問"),
      AIMessagesRequest.Message(role: .assistant, content: "秘密の回答"),
    ]
    for output in [
      String(describing: messages[0]), String(reflecting: messages[0]),
      String(describing: messages), String(reflecting: messages), dumped(messages),
      dumped(AIMessagesRequest(system: "秘密の指示", messages: messages)),
    ] {
      #expect(!output.contains("秘密"))
    }
  }

  private func dumped(_ value: some Any) -> String {
    var output = ""
    dump(value, to: &output)
    return output
  }

  @Test(
    "TRN-03, ASK-05: message_start より前の本文・終わりは、不完全な応答として失敗にする",
    arguments: [
      Self.textDelta("あ"),
      #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}"#,
      #"{"type":"message_stop"}"#,
    ])
  func requiresMessageStart(_ first: String) async {
    let transport = StubTransport(
      .response(status: 200, body: Self.sse([first, Self.messageStop])))
    let events = await collect(provider(transport).stream(request))
    #expect(events.last == .failed(.provider(.invalidResponse)))
    #expect(!events.contains(.finished(nil)))
  }

  @Test("TRN-03, ASK-05: text_delta の本文が欠けた応答は失敗にし、空の本文は読み飛ばす")
  func textDeltaWithoutText() async {
    let missing = #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta"}}"#
    let broken = await collect(
      provider(
        StubTransport(
          .response(
            status: 200,
            body: Self.sse([
              Self.messageStart, missing, Self.messageDelta("end_turn"), Self.messageStop,
            ])))
      ).stream(request))
    #expect(broken.last == .failed(.provider(.invalidResponse)))
    #expect(!broken.contains(.finished(nil)))

    let empty = await collect(
      provider(
        StubTransport(
          .response(
            status: 200,
            body: Self.sse([
              Self.messageStart, Self.textDelta(""), Self.textDelta("答え"),
              Self.messageDelta("end_turn"), Self.messageStop,
            ])))
      ).stream(request))
    #expect(empty.contains(.text("答え")))
    #expect(!empty.contains(.text("")))
    #expect(!empty.contains { if case .failed = $0 { true } else { false } })
  }
}
