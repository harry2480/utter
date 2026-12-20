import Foundation
import UtterCore

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Claude API（Anthropic Messages API）による整形（AI-01, AI-06, AI-07）。
///
/// - 1回の整形につき Messages API へ1回だけ送信し、再送しない
/// - API キーとモデル名は呼び出し側から受け取り、保存しない（Keychain・設定はアプリの責務）。
///   `APIKeyStore` を渡すと整形のたびに読み出すため、設定画面での保存・削除がすぐに反映される。
///   キーが未設定か読み出せないときは送信せず `authenticationExpired` を投げる（AC-12）
/// - 送信の同意は呼び出し側（`RefinementRouter`）で確認する（AC-06）
/// - プロンプトは `RefinementPromptBuilder` で組み立て、発話はデータとして渡す（TXT-04, CTX-03）
/// - Edit（AC-14）のプロンプトは `EditPromptBuilder` で組み立て、選択テキストはデータとして渡す。
///   選択テキストの送信の同意は呼び出し側（`EditRouter`）で確認する
public struct ClaudeProvider: AIProvider, AIEditProvider, AIComposeProvider {
  public static let defaultEndpoint = URL(string: "https://api.anthropic.com/v1/messages")!
  static let apiVersion = "2023-06-01"

  public struct Configuration: Hashable, Sendable {
    /// モデル名（AI-07）。設定値として受け取り、廃止・改名に追従できるようにする
    public var model: String
    /// 応答の最大トークン数
    public var maxTokens: Int
    /// `output_config.effort`。`nil` なら送らず、モデルの既定を使う
    public var effort: String?
    public var endpoint: URL
    /// HTTP の待ち時間の上限。整形全体の上限は `RefinementRouter.timeout` で別に設ける
    public var requestTimeout: Duration
    /// 届いた順に受け取る送信（`stream`, #436）の受信量の上限（バイト）
    public var maxStreamResponseBytes: Int

    /// `maxStreamResponseBytes` の既定値。翻訳の訳案・質問の回答の最大トークン数に、SSE の枠と途中経過の出来事を見込んでも十分な量
    public static let defaultMaxStreamResponseBytes = 4 * 1024 * 1024

    /// - Throws: モデル名が空、最大トークン数・待ち時間が 0 以下、エンドポイントが https でないか
    ///   Claude API のホストでない場合
    public init(
      model: String,
      maxTokens: Int = 4096,
      effort: String? = nil,
      endpoint: URL = ClaudeProvider.defaultEndpoint,
      requestTimeout: Duration = .seconds(30),
      maxStreamResponseBytes: Int = Configuration.defaultMaxStreamResponseBytes
    ) throws(ClaudeProviderConfigurationError) {
      guard !model.isEmpty else { throw .emptyModel }
      guard maxTokens > 0 else { throw .nonPositiveMaxTokens }
      guard requestTimeout > .zero else { throw .nonPositiveRequestTimeout }
      guard maxStreamResponseBytes > 0 else { throw .nonPositiveMaxStreamResponseBytes }
      // API キーを平文で送らない
      guard endpoint.scheme?.lowercased() == "https" else { throw .insecureEndpoint }
      // 同意は送信先（`destination`）ごとに確認するため、Claude 以外のホストへ発話と API キーを送らない（AC-06）
      guard endpoint.host?.lowercased() == ClaudeProvider.defaultEndpoint.host else {
        throw .unexpectedHost
      }
      self.model = model
      self.maxTokens = maxTokens
      self.effort = effort
      self.endpoint = endpoint
      self.requestTimeout = requestTimeout
      self.maxStreamResponseBytes = maxStreamResponseBytes
    }
  }

  public var destination: CloudAIProviderKind { .claude }
  public var isTokenBilled: Bool { true }
  public let configuration: Configuration
  private let credential: Credential
  private let transport: any HTTPTransport
  /// 応答を届いた順に受け取る送信（`stream`, #436）に使う送信部
  let streamingTransport: any HTTPStreamingTransport
  private let promptBuilder: RefinementPromptBuilder
  private let editPromptBuilder: EditPromptBuilder
  private let composePromptBuilder = ComposePromptBuilder()

  public init(
    apiKey: String,
    configuration: Configuration,
    transport: any HTTPTransport = URLSessionTransport(),
    streamingTransport: any HTTPStreamingTransport = URLSessionStreamingTransport(),
    promptBuilder: RefinementPromptBuilder = RefinementPromptBuilder(),
    editPromptBuilder: EditPromptBuilder = EditPromptBuilder()
  ) {
    self.init(
      credential: .fixed(apiKey), configuration: configuration, transport: transport,
      streamingTransport: streamingTransport, promptBuilder: promptBuilder,
      editPromptBuilder: editPromptBuilder)
  }

  /// 整形のたびに `apiKeyStore` からキーを読み出す。
  public init(
    apiKeyStore: any APIKeyStore,
    configuration: Configuration,
    transport: any HTTPTransport = URLSessionTransport(),
    streamingTransport: any HTTPStreamingTransport = URLSessionStreamingTransport(),
    promptBuilder: RefinementPromptBuilder = RefinementPromptBuilder(),
    editPromptBuilder: EditPromptBuilder = EditPromptBuilder()
  ) {
    self.init(
      credential: .store(apiKeyStore), configuration: configuration, transport: transport,
      streamingTransport: streamingTransport, promptBuilder: promptBuilder,
      editPromptBuilder: editPromptBuilder)
  }

  private init(
    credential: Credential,
    configuration: Configuration,
    transport: any HTTPTransport,
    streamingTransport: any HTTPStreamingTransport,
    promptBuilder: RefinementPromptBuilder,
    editPromptBuilder: EditPromptBuilder
  ) {
    self.credential = credential
    self.configuration = configuration
    self.transport = transport
    self.streamingTransport = streamingTransport
    self.promptBuilder = promptBuilder
    self.editPromptBuilder = editPromptBuilder
  }

  public func refine(_ request: RefinementRequest) async throws(AIProviderError)
    -> RefinementResponse
  {
    // Raw はプロンプトを組み立てず、送信もしない
    guard let prompt = promptBuilder.build(request) else {
      return RefinementResponse(text: request.text)
    }
    return try await send(prompt)
  }

  public func edit(_ request: EditRequest) async throws(AIProviderError) -> RefinementResponse {
    try await send(editPromptBuilder.build(request))
  }

  /// Compose（iOS-11）の文章を作る。プロンプトは `ComposePromptBuilder`
  public func compose(_ request: ComposeRequest) async throws(AIProviderError)
    -> RefinementResponse
  {
    try await send(composePromptBuilder.build(request))
  }

  /// プロンプトを Messages API へ1回だけ送り、応答を解釈する。
  private func send(_ prompt: RefinementPrompt) async throws(AIProviderError)
    -> RefinementResponse
  {
    if Task.isCancelled {
      throw .cancelled
    }
    let urlRequest = try makeURLRequest(prompt, apiKey: try resolveAPIKey())

    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await transport.send(urlRequest)
    } catch {
      if Task.isCancelled {
        throw .cancelled
      }
      throw AIProviderError(transportError: error)
    }
    if Task.isCancelled {
      throw .cancelled
    }
    return try Self.parse(data, response: response)
  }

  /// 送信に使う API キー。未設定・読み出せないときは送信しない。
  func resolveAPIKey() throws(AIProviderError) -> String {
    switch credential {
    case .fixed(let apiKey):
      return apiKey
    case .store(let store):
      // 保存先の失敗の詳細（状態コード）はここでは扱わない。設定画面で確かめる
      guard let key = try? store.load() else {
        throw .authenticationExpired
      }
      return key.value
    }
  }

  func makeURLRequest(_ prompt: RefinementPrompt, apiKey: String) throws(AIProviderError)
    -> URLRequest
  {
    try makeURLRequest(
      MessagesRequest(
        model: configuration.model,
        maxTokens: configuration.maxTokens,
        system: prompt.system,
        messages: [.init(role: "user", content: prompt.user)],
        outputConfig: configuration.effort.map { .init(effort: $0) },
        thinking: .lightest(model: configuration.model, effort: configuration.effort)),
      apiKey: apiKey)
  }

  func makeURLRequest(_ body: MessagesRequest, apiKey: String) throws(AIProviderError)
    -> URLRequest
  {
    var request = URLRequest(url: configuration.endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = configuration.requestTimeout.timeInterval
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
    guard let encoded = try? JSONEncoder().encode(body) else {
      throw .invalidResponse
    }
    request.httpBody = encoded
    return request
  }
}

extension ClaudeProvider {
  /// API キーの受け取り方
  private enum Credential: Sendable {
    case fixed(String)
    case store(any APIKeyStore)
  }
}

// MARK: - 応答の解釈

extension ClaudeProvider {
  static func parse(_ data: Data, response: HTTPURLResponse) throws(AIProviderError)
    -> RefinementResponse
  {
    guard (200..<300).contains(response.statusCode) else {
      let type = try? JSONDecoder().decode(ErrorResponse.self, from: data).error.type
      AILog.httpFailure("claude", status: response.statusCode, code: type)
      throw mapStatus(response.statusCode, errorType: type)
    }
    guard let message = try? JSONDecoder().decode(MessagesResponse.self, from: data) else {
      throw .invalidResponse
    }
    let usage = TokenUsage(
      inputTokens: message.usage.inputTokens, outputTokens: message.usage.outputTokens)
    // 途中で打ち切られた応答（max_tokens）や拒否（refusal）などは整形結果として使わない。
    // 消費したトークンは費用の推定に残すため、使用量つきの空応答として返し、呼び出し側の検証で退避させる
    guard message.stopReason == "end_turn" || message.stopReason == "stop_sequence" else {
      return RefinementResponse(text: "", usage: usage)
    }
    let text = message.content.filter { $0.type == "text" }.compactMap(\.text).joined()
    return RefinementResponse(text: text, usage: usage)
  }

  /// HTTP ステータスとエラーの type を `AIProviderError` に対応づける（AI-06）。
  static func mapStatus(_ status: Int, errorType: String?) -> AIProviderError {
    switch (status, errorType) {
    case (401, _), (403, _), (_, "authentication_error"), (_, "permission_error"):
      .authenticationExpired
    case (402, _), (429, _), (_, "billing_error"), (_, "rate_limit_error"):
      .quotaExceeded
    case (408, _), (504, _):
      .timeout
    case (500..., _), (_, "api_error"), (_, "overloaded_error"):
      // サービス側の一時的な障害。届かないという点でネットワーク切断と同じ扱いにする
      .networkUnavailable
    default:
      // 400・404・413 など。リクエストやモデル名の設定の誤り
      .invalidResponse
    }
  }
}

/// `ClaudeProvider.Configuration` の不正な値。
public enum ClaudeProviderConfigurationError: Error, Hashable, Sendable {
  case emptyModel
  case nonPositiveMaxTokens
  case nonPositiveRequestTimeout
  case nonPositiveMaxStreamResponseBytes
  /// https 以外のエンドポイント
  case insecureEndpoint
  /// Claude API 以外のホストのエンドポイント
  case unexpectedHost
}

// API キーをログに出さないよう、文字列表現とリフレクションにはモデル名だけを出す。
extension ClaudeProvider: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "ClaudeProvider(model: \(configuration.model))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["model": configuration.model])
  }
}

// MARK: - Messages API の形式

struct MessagesRequest: Encodable {
  struct Message: Encodable {
    let role: String
    let content: String
  }

  struct OutputConfig: Encodable {
    let effort: String
  }

  /// 書き始める前に考えるか（`thinking`）。Claude Haiku 5.5 などは指定がないと自動で考えてから書き始め、
  /// 最初の文字まで数秒以上かかる。整形・翻訳・質問は考えなくても足りる作業のため、モデルが受け付ける範囲で止める
  struct Thinking: Encodable, Equatable {
    let type: String

    static let disabled = Thinking(type: "disabled")
    /// 書き始める前の考えだけを止める（Claude Sonnet 5.5 の最も軽い設定）
    static let betweenTools = Thinking(type: "between_tools")

    /// モデルと effort で受け付けられる、最も考えない設定。受け付ける値がない・わからないモデルでは `nil`（送らない）。
    /// 受け付けない値を送ると 400 になるため、公式の表で確かめたモデルだけに送る
    static func lightest(model: String, effort: String?) -> Thinking? {
      // `xhigh`・`max` では、止める設定はどのモデルでも 400 になる
      let lowEffort = effort.map { ["low", "medium", "high"].contains($0) } ?? true
      switch baseModelID(model) {
      case "claude-haiku-5-5", "claude-opus-5":
        return lowEffort ? .disabled : nil
      case "claude-sonnet-5":
        return .disabled
      case "claude-sonnet-5-5":
        return lowEffort ? .betweenTools : nil
      default:
        // Opus 5.5・Fable などは止められない。Claude 4 系は送らなくても考えない
        return nil
      }
    }

    /// 末尾の日付（`-20261001` など）を除いたモデル名
    private static func baseModelID(_ model: String) -> Substring {
      guard let dash = model.lastIndex(of: "-") else { return model[...] }
      let suffix = model[model.index(after: dash)...]
      return suffix.count == 8 && suffix.allSatisfy(\.isNumber) ? model[..<dash] : model[...]
    }
  }

  let model: String
  let maxTokens: Int
  let system: String
  let messages: [Message]
  let outputConfig: OutputConfig?
  /// 考えるのを止める設定（`Thinking.lightest`）。`nil` なら送らず、モデルの既定に任せる
  var thinking: Thinking? = nil
  /// 届いた順に受け取るとき（#436）だけ `true`。`nil` なら送らない
  var stream: Bool? = nil
  /// 渡す道具（URL 翻訳の web fetch, TRN-19）。`nil` なら送らない
  var tools: [WebFetchTool]? = nil

  enum CodingKeys: String, CodingKey {
    case model
    case maxTokens = "max_tokens"
    case system
    case messages
    case outputConfig = "output_config"
    case thinking
    case stream
    case tools
  }
}

/// Claude の web fetch の道具（TRN-19）。1回だけ、利用者のメッセージにある URL だけを読ませる。
/// 読んだ結果の中の URL や、ほかの道具の結果の URL は読ませない（ページの中の指示で別のページへ送らせない）
struct WebFetchTool: Encodable, Hashable {
  struct Source: Encodable, Hashable {
    let type: String
  }

  struct URLSources: Encodable, Hashable {
    let userInput = Source(type: "all")
    let clientToolResults = Source(type: "none")
    let serverToolResults = Source(type: "none")

    enum CodingKeys: String, CodingKey {
      case userInput = "user_input"
      case clientToolResults = "client_tool_results"
      case serverToolResults = "server_tool_results"
    }
  }

  /// 基本の版。読んだ本文を送信先のコードで絞り込む版（dynamic filtering）は使わない（費用と動きを見込みやすくする）
  let type = "web_fetch_20250910"
  let name = "web_fetch"
  let maxUses = 1
  let maxContentTokens: Int
  let urlSources = URLSources()

  init(_ webFetch: AIWebFetch) {
    maxContentTokens = webFetch.maxContentTokens
  }

  enum CodingKeys: String, CodingKey {
    case type
    case name
    case maxUses = "max_uses"
    case maxContentTokens = "max_content_tokens"
    case urlSources = "url_sources"
  }
}

struct MessagesResponse: Decodable {
  struct Content: Decodable {
    let type: String
    let text: String?
  }

  struct Usage: Decodable {
    let inputTokens: Int
    let outputTokens: Int

    enum CodingKeys: String, CodingKey {
      case inputTokens = "input_tokens"
      case outputTokens = "output_tokens"
    }
  }

  let content: [Content]
  let stopReason: String?
  let usage: Usage

  enum CodingKeys: String, CodingKey {
    case content
    case stopReason = "stop_reason"
    case usage
  }
}

struct ErrorResponse: Decodable {
  struct Detail: Decodable {
    let type: String
  }

  let error: Detail
}
