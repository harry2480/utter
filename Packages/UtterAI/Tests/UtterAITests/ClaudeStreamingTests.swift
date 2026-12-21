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
    // 受け付ける値のわからないモデルには thinking を送らない（400 を避ける）
    #expect(json["thinking"] == nil)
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

  static func fetchBody(_ result: String, texts: [String] = ["要約"]) -> String {
    sse(
      [
        messageStart,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"srvtoolu_1","name":"web_fetch","input":{}}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"url\":\"https://example.com\"}"}}"#,
        #"{"type":"content_block_stop","index":0}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_1","content":\#(result)}}"#,
        #"{"type":"content_block_stop","index":1}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
      ] + texts.map(textDelta) + [messageDelta("end_turn"), messageStop])
  }

  static let fetchedResult =
    #"{"type":"web_fetch_result","url":"https://example.com","content":{"type":"document","source":{"type":"text","media_type":"text/plain","data":"ページの本文"}}}"#

  private var fetchRequest: AIMessagesRequest {
    AIMessagesRequest(
      system: "読む", messages: [.init(role: .user, content: "https://example.com")],
      webFetch: AIWebFetch(maxContentTokens: 1_000))
  }

  @Test("TRN-19: web fetch を1回だけ、利用者の入力の URL だけに使える形で渡す")
  func sendsWebFetchTool() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.fetchBody(Self.fetchedResult)))

    _ = await collect(provider(transport).stream(fetchRequest))

    let body = try #require(transport.requests.withLock { $0.first?.httpBody })
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    let tools = try #require(json["tools"] as? [[String: Any]])
    #expect(tools.count == 1)
    #expect(tools.first?["type"] as? String == "web_fetch_20250910")
    #expect(tools.first?["name"] as? String == "web_fetch")
    #expect(tools.first?["max_uses"] as? Int == 1)
    #expect(tools.first?["max_content_tokens"] as? Int == 1_000)
    let sources = try #require(tools.first?["url_sources"] as? [String: [String: String]])
    #expect(sources["user_input"]?["type"] == "all")
    #expect(sources["client_tool_results"]?["type"] == "none")
    #expect(sources["server_tool_results"]?["type"] == "none")
  }

  @Test("TRN-19: 道具を渡さない送信には tools を付けない")
  func omitsToolsWithoutWebFetch() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.body(["a"])))

    _ = await collect(provider(transport).stream(request))

    let body = try #require(transport.requests.withLock { $0.first?.httpBody })
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["tools"] == nil)
  }

  @Test("TRN-19: ページを読めたら、道具の区切りは読み飛ばして本文だけを返す")
  func streamsTextAfterFetch() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.fetchBody(Self.fetchedResult)))

    let events = await collect(provider(transport).stream(fetchRequest))

    #expect(events.contains(.text("要約")))
    #expect(!events.contains(.text("ページの本文")))
    #expect(events.last == .finished(TokenUsage(inputTokens: 25, outputTokens: 15)))
  }

  @Test("TRN-19: 読んだ本文の見積もりが上限の 9 割に届いたら、後ろが切れた見込みを知らせる（本文は返さない）")
  func reportsLimitedPageContent() async {
    func result(_ data: String) -> String {
      #"{"type":"web_fetch_result","url":"https://example.com","content":{"type":"document","source":{"type":"text","media_type":"text/plain","data":"\#(data)"}}}"#
    }
    // 上限は 1,000 トークン。日本語は 1 文字 1 トークン、英数字は 4 文字 1 トークンと見積もる
    let long = await collect(
      provider(
        StubTransport(
          .response(status: 200, body: Self.fetchBody(result(String(repeating: "あ", count: 900)))))
      )
      .stream(fetchRequest))
    #expect(long.contains(.pageContentLimited))
    #expect(long.last == .finished(TokenUsage(inputTokens: 25, outputTokens: 15)))

    let ascii = await collect(
      provider(
        StubTransport(
          .response(status: 200, body: Self.fetchBody(result(String(repeating: "a", count: 3_000))))
        )
      )
      .stream(fetchRequest))
    #expect(!ascii.contains(.pageContentLimited))

    let short = await collect(
      provider(StubTransport(.response(status: 200, body: Self.fetchBody(Self.fetchedResult))))
        .stream(fetchRequest))
    #expect(!short.contains(.pageContentLimited))
  }

  @Test(
    "TRN-19: ページを読めなかったら、本文があっても読めなかった理由の失敗にする",
    arguments: [
      ("url_not_accessible", AIWebFetchFailure.notAccessible),
      ("url_not_allowed", .notAllowed), ("url_not_in_prior_context", .notAllowed),
      ("unsupported_content_type", .unsupportedContent), ("content_too_large", .unsupportedContent),
      ("unavailable", .unavailable), ("too_many_requests", .unavailable),
    ])
  func fetchErrors(_ code: String, _ expected: AIWebFetchFailure) async throws {
    let result = #"{"type":"web_fetch_tool_result_error","error_code":"\#(code)"}"#
    let transport = StubTransport(
      .response(status: 200, body: Self.fetchBody(result, texts: ["読めませんでした"])))

    let events = await collect(provider(transport).stream(fetchRequest))

    #expect(events.last == .failed(.pageUnavailable(expected)))
  }

  @Test("TRN-19: ページを読む前の本文は流さず、読んだ後の本文の区切りの間に改行を入れて区切りの行を行の先頭から始める")
  func separatesTextBlocks() async throws {
    let body = Self.sse([
      Self.messageStart,
      #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
      Self.textDelta(#"読みます。\n@@N:natural\n先走った要約"#),
      #"{"type":"content_block_stop","index":0}"#,
      #"{"type":"content_block_start","index":1,"content_block":{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_1","content":\#(Self.fetchedResult)}}"#,
      #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
      Self.textDelta("読みました。"),
      #"{"type":"content_block_stop","index":2}"#,
      #"{"type":"content_block_start","index":3,"content_block":{"type":"text","text":""}}"#,
      Self.textDelta("@@N:natural"), Self.messageDelta("end_turn"), Self.messageStop,
    ])
    let transport = StubTransport(.response(status: 200, body: body))

    let events = await collect(provider(transport).stream(fetchRequest))

    let texts = events.compactMap { event -> String? in
      if case .text(let text) = event { text } else { nil }
    }
    #expect(texts.joined() == "読みました。\n@@N:natural")
    // ページを読んだ結果が届いたら、最初の断片の時間切れを止めるよう、空の本文を進んでいる印として返す
    #expect(texts.first == "")
    #expect(events.last == .finished(TokenUsage(inputTokens: 25, outputTokens: 15)))
  }

  @Test("TRN-19: 結果の区切りの中身がない・形が違うときは、読めなかった側に倒す")
  func malformedFetchResult() async throws {
    let missing = Self.fetchBody("null")
    let unknown = Self.fetchBody(#"{"type":"something_new"}"#)
    let array = Self.fetchBody("[]")
    let string = Self.fetchBody(#""broken""#)
    for body in [missing, unknown, array, string] {
      let transport = StubTransport(.response(status: 200, body: body))
      let events = await collect(provider(transport).stream(fetchRequest))
      #expect(events.last == .failed(.pageUnavailable(.unavailable)))
    }
  }

  @Test("TRN-19: 読めなかった後の本文は流さない。読めた後に2回目の失敗が届いても読めたまま")
  func textAfterFailureIsHidden() async throws {
    let failed = #"{"type":"web_fetch_tool_result_error","error_code":"url_not_accessible"}"#
    let transport = StubTransport(
      .response(status: 200, body: Self.fetchBody(failed, texts: ["推測の要約"])))
    let events = await collect(provider(transport).stream(fetchRequest))
    #expect(!events.contains(.text("推測の要約")))

    let twice = Self.sse([
      Self.messageStart,
      #"{"type":"content_block_start","index":0,"content_block":{"type":"web_fetch_tool_result","tool_use_id":"a","content":\#(Self.fetchedResult)}}"#,
      #"{"type":"content_block_start","index":1,"content_block":{"type":"web_fetch_tool_result","tool_use_id":"b","content":{"type":"web_fetch_tool_result_error","error_code":"max_uses_exceeded"}}}"#,
      #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
      Self.textDelta("要約"), Self.messageDelta("end_turn"), Self.messageStop,
    ])
    let second = await collect(
      provider(StubTransport(.response(status: 200, body: twice))).stream(fetchRequest))
    #expect(second.contains(.text("要約")))
    #expect(second.last == .finished(TokenUsage(inputTokens: 25, outputTokens: 15)))
  }

  @Test("TRN-19: ページを読みに行かずに答えたら、読めなかった失敗にする")
  func notFetched() async throws {
    let transport = StubTransport(.response(status: 200, body: Self.body(["推測の要約"])))

    let events = await collect(provider(transport).stream(fetchRequest))

    #expect(events.last == .failed(.pageUnavailable(.notFetched)))
  }

  @Test("TRN-19: 一時停止（pause_turn）は続きを送らず失敗にする")
  func pauseTurnFails() async throws {
    let transport = StubTransport(
      .response(status: 200, body: Self.body(["途中"], stopReason: "pause_turn")))

    let events = await collect(provider(transport).stream(fetchRequest))

    #expect(events.last == .failed(.provider(.invalidResponse)))
    #expect(transport.requests.withLock { $0.count } == 1)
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
