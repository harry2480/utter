import Foundation
import Testing
import UtterCore

@testable import UtterAI

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

struct ClaudeProviderAPIKeyStoreTests {
  private typealias StubTransport = ClaudeProviderTests.StubTransport

  private let request = RefinementRequest(text: "えーと明日の会議です", mode: .natural)
  // swift-format-ignore: NeverUseForceTry
  private let configuration = try! ClaudeProvider.Configuration(model: "test-model")

  private func provider(_ store: StubAPIKeyStore, _ transport: StubTransport) -> ClaudeProvider {
    ClaudeProvider(apiKeyStore: store, configuration: configuration, transport: transport)
  }

  private func successTransport() -> StubTransport {
    StubTransport(.response(status: 200, body: ClaudeProviderTests.successBody))
  }

  @Test("AC-12: 保存先のキーを整形のたびに読み出して送る")
  func readsKeyForEachRequest() async throws {
    let store = StubAPIKeyStore(key: try APIKey("sk-ant-first"))
    let transport = successTransport()
    let provider = provider(store, transport)

    _ = try await provider.refine(request)
    try store.save(try APIKey("sk-ant-second"))
    _ = try await provider.refine(request)

    let keys = transport.requests.withLock { $0.map { $0.value(forHTTPHeaderField: "x-api-key") } }
    #expect(keys == ["sk-ant-first", "sk-ant-second"])
  }

  @Test("AC-12: キーが未設定・読み出せないなら送信せずに authenticationExpired を投げる", arguments: [false, true])
  func missingKeyDoesNotSend(loadFails: Bool) async throws {
    let store = StubAPIKeyStore()
    if loadFails {
      try store.save(try APIKey("sk-ant-first"))
      store.setFailure(.operationFailed(code: -25308), for: .load)
    }
    let transport = successTransport()

    await #expect(throws: AIProviderError.authenticationExpired) {
      try await provider(store, transport).refine(request)
    }
    #expect(transport.requests.withLock { $0.isEmpty })
  }

  @Test("AC-12: 固定のキー・保存先のキーのどちらで作っても文字列表現とリフレクションにキーを出さない")
  func descriptionHidesFixedKey() throws {
    let fixed = ClaudeProvider(
      apiKey: "sk-ant-secret-value", configuration: configuration, transport: successTransport())

    #expect(!String(describing: fixed).contains("secret"))
    #expect(!String(reflecting: fixed).contains("secret"))
    var dumped = ""
    dump(fixed, to: &dumped)
    #expect(!dumped.contains("secret"))

    let stored = provider(
      StubAPIKeyStore(key: try APIKey("sk-ant-secret-value")), successTransport())

    #expect(!String(describing: stored).contains("secret"))
    #expect(!String(reflecting: stored).contains("secret"))
  }
}
