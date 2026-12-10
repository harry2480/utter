import Testing
import UtterCore

@testable import UtterAI

/// 送信部を監視し、同意の状態ごとに外部への送信の有無を確かめる（AC-06）。
///
/// 実際の `ClaudeProvider` を `RefinementRouter` につなぎ、HTTP の送信部だけを記録用に差し替える。
struct ConsentTransmissionTests {
  /// 同意の状態の組み合わせ（AC-06）。全対象の全組み合わせ（3^12 通り）は多すぎるため、
  /// どの対象についても「その対象だけを未同意・同意・撤回にし、ほかの対象は次のどれかにした」状態を並べる。
  /// - ほかはすべて未同意・すべて同意・すべて撤回
  /// - ほかを3通りにずらして割り当てたもの（隣の対象とは違う状態になる）
  ///
  /// どの対象にも「その対象は未同意・撤回で、ほかはすべて同意」の状態が含まれるため、別の同意で送ってしまう誤りを検出できる
  static let allConsentStates: [ConsentState] = {
    let statuses: [ConsentStatus] = [.notGranted, .granted, .revoked]
    let scopes = ConsentScope.allCases
    let backgrounds: [[ConsentStatus]] =
      statuses.map { status in scopes.map { _ in status } }
      + statuses.indices.map { shift in
        scopes.indices.map { statuses[($0 + shift) % statuses.count] }
      }
    var states: [ConsentState] = []
    for (focus, scope) in scopes.enumerated() {
      for status in statuses {
        for background in backgrounds {
          var assignment = background
          assignment[focus] = status
          let state = consentState(Dictionary(uniqueKeysWithValues: zip(scopes, assignment)))
          if !states.contains(state) { states.append(state) }
        }
      }
    }
    return states
  }()

  /// 操作の履歴から、指定した状態の `ConsentState` を作る
  static func consentState(_ statuses: [ConsentScope: ConsentStatus]) -> ConsentState {
    var state = ConsentState()
    for (scope, status) in statuses {
      switch status {
      case .notGranted: break
      case .granted: state.grant(scope)
      case .revoked:
        state.grant(scope)
        state.revoke(scope)
      }
    }
    return state
  }

  /// `allConsentStates` のうち、`scope` が同意の状態の数。期待値は判定の対象（`ConsentState.allows`）を使わずに数える
  static func grantedStateCount(of scope: ConsentScope) -> Int {
    allConsentStates.filter { $0.status(of: scope) == .granted }.count
  }

  // swift-format-ignore: NeverUseForceTry
  private let configuration = try! ClaudeProvider.Configuration(model: "test-model", maxTokens: 512)

  private func router(_ transport: ClaudeProviderTests.StubTransport) throws -> RefinementRouter {
    try RefinementRouter(
      provider: ClaudeProvider(
        apiKey: "sk-test-secret", configuration: configuration, transport: transport))
  }

  private func request(_ mode: RefinementMode) -> RefinementRequest {
    RefinementRequest(text: "えーと明日の会議は10時からです", mode: mode, style: .polite)
  }

  @Test("AC-06: 同意の組み合わせは、どの対象も未同意・同意・撤回を含み、ほかがすべて同意の状態も含む", arguments: ConsentScope.allCases)
  func coversEveryScope(_ scope: ConsentScope) {
    let states = Self.allConsentStates
    #expect(Set(states).count == states.count)
    for status in [ConsentStatus.notGranted, .granted, .revoked] {
      #expect(states.contains { $0.status(of: scope) == status })
      #expect(
        states.contains { state in
          state.status(of: scope) == status
            && ConsentScope.allCases.allSatisfy { $0 == scope || state.status(of: $0) == .granted }
        })
    }
  }

  @Test(
    "AC-06: Claude への整形の同意がある状態でだけ送信し、それ以外の同意の状態では送信が0件",
    arguments: [RefinementMode.natural, .structured])
  func sendsOnlyWithRefinementConsent(_ mode: RefinementMode) async throws {
    var sentStates = 0
    for consent in Self.allConsentStates {
      let transport = ClaudeProviderTests.StubTransport(
        .response(status: 200, body: ClaudeProviderTests.successBody))

      let outcome = try await router(transport).refine(
        request(mode), consent: { consent }, budget: nil, sensitivity: { .allowedInput })

      let sent = transport.requests.withLock { $0.map(\.url?.host) }
      // 期待値は判定の対象（ConsentState.allows）を使わず、同意の状態から直接求める
      if consent.status(of: .transmission(.textRefinement(.claude))) == .granted {
        #expect(sent == ["api.anthropic.com"])
        #expect(outcome.source == .cloud)
        sentStates += 1
      } else {
        #expect(sent.isEmpty)
        #expect(outcome.source == .localFallback(.consentNotGranted))
      }
    }
    #expect(sentStates == Self.grantedStateCount(of: .transmission(.textRefinement(.claude))))
    #expect(sentStates > 0)
  }

  @Test("AC-06: Raw モードはどの同意の状態でも送信が0件")
  func rawNeverSends() async throws {
    for consent in Self.allConsentStates {
      let transport = ClaudeProviderTests.StubTransport(
        .response(status: 200, body: ClaudeProviderTests.successBody))

      let outcome = try await router(transport).refine(
        request(.raw), consent: { consent }, budget: nil, sensitivity: { .allowedInput })

      #expect(transport.requests.withLock { $0.isEmpty })
      #expect(outcome.source == .raw)
    }
  }

  @Test("AC-06: 送信先への整形の同意があれば、Claude 以外の送信先にも送信する")
  func sendsToOtherDestinationWithItsConsent() async throws {
    let chatGPT = StubAIProvider(behavior: .echo, destination: .chatGPT)
    let router = try RefinementRouter(provider: chatGPT)

    let outcome = try await router.refine(
      request(.natural), consent: { .refinementGranted(.chatGPT) }, budget: nil,
      sensitivity: { .allowedInput })

    #expect(await chatGPT.callCount == 1)
    #expect(outcome.source == .cloud)
  }

  @Test(
    "AC-06: Edit の選択テキスト・音声・自動切り替えへの同意では整形の送信をしない",
    arguments: [
      ConsentScope.transmission(.editSelection(.chatGPT)), .transmission(.speechRecognition),
      .crossProviderFallback,
    ])
  func otherScopeConsentDoesNotAllowSending(_ scope: ConsentScope) async throws {
    let chatGPT = StubAIProvider(behavior: .echo, destination: .chatGPT)
    let router = try RefinementRouter(provider: chatGPT)
    var consent = ConsentState()
    consent.grant(scope)

    let outcome = try await router.refine(
      request(.natural), consent: { [consent] in consent }, budget: nil,
      sensitivity: { .allowedInput })

    #expect(await chatGPT.callCount == 0)
    #expect(outcome.source == .localFallback(.consentNotGranted))
  }

  @Test("AC-06: 別の送信先への整形の同意では送信しない")
  func otherDestinationConsentDoesNotAllowSending() async throws {
    let chatGPT = StubAIProvider(behavior: .echo, destination: .chatGPT)
    let router = try RefinementRouter(provider: chatGPT)

    let outcome = try await router.refine(
      request(.natural), consent: { .refinementGranted(.claude) }, budget: nil,
      sensitivity: { .allowedInput })

    #expect(await chatGPT.callCount == 0)
    #expect(outcome.source == .localFallback(.consentNotGranted))
  }
}
