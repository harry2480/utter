import Synchronization
import Testing
import UtterCore

@testable import UtterAI

struct RefinementRouterTests {
  private let request = RefinementRequest(
    text: "えーと明日の会議は10時からです", mode: .natural, style: .polite)

  /// 退避先として固定の本文を返すローカル整形
  private struct FixedLocalRefiner: LocalRefiner {
    let text: String

    func refine(_ request: RefinementRequest) -> String {
      text
    }
  }

  /// キャンセルに応じず、30秒たつまで応答しないプロバイダー。
  ///
  /// 混んだ環境でも揺れないよう、経過時間ではなく「戻った時点でまだ応答していないこと」で待たなかったことを確かめる。
  /// 30秒は、応答を待ってしまう実装のときにテストが止まらず失敗で終わるための上限
  private final class UncooperativeProvider: AIProvider {
    var destination: CloudAIProviderKind { .claude }
    var isTokenBilled: Bool { true }
    var hasResponded: Bool { responded.withLock { $0 } }

    private let responded = Mutex(false)
    private let calls = AsyncStream.makeStream(of: Void.self)

    func refine(_ request: RefinementRequest) async throws(AIProviderError) -> RefinementResponse {
      calls.continuation.yield()
      await Task.detached {
        try? await Task.sleep(for: .seconds(30))
      }.value
      responded.withLock { $0 = true }
      return RefinementResponse(text: request.text)
    }

    /// `refine` が呼ばれるまで待つ
    func waitUntilCalled() async {
      for await _ in calls.stream { return }
    }
  }

  @Test("AC-16: 検証を通った応答はクラウド整形の結果として返す")
  func returnsValidatedCloudResponse() async throws {
    let usage = TokenUsage(inputTokens: 20, outputTokens: 10)
    let stub = StubAIProvider(behavior: .respond("明日の会議は10時からです。", usage: usage))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(
      outcome == RefinementOutcome(text: "明日の会議は10時からです。", source: .cloud, usage: usage))
    #expect(outcome.fallbackReason == nil)
    #expect(await stub.receivedRequests == [request])
  }

  @Test(
    "TXT-02, #291: 検証を通った応答に残った紛れのないフィラーを除き、普通の語にもなるもの・保護対象は変えない")
  func removesUnambiguousFillersFromResponse() async throws {
    let spoken = "えーと あの人に うーん 明日 えっと 10時に まあ 聞いてみる"
    let stub = StubAIProvider(behavior: .respond("えーと、あの人に、うーん明日10時に、まあ聞いてみる。"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: spoken, mode: .natural), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.source == .cloud)
    #expect(outcome.text == "あの人に、明日10時に、まあ聞いてみる。")
  }

  @Test("TXT-02, #291: 辞書語・記号に変えた語の中のフィラーに似た文字は除かない")
  func keepsProtectedTermsWhenRemovingFillers() async throws {
    let stub = StubAIProvider(behavior: .respond("えーと、うーんカンパニーに連絡する。"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: "えーと うーんカンパニーに連絡する", mode: .natural, dictionaryTerms: ["うーんカンパニー"]),
      consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "うーんカンパニーに連絡する。")
  }

  @Test("TXT-02, #291: フィラーを多く除いた応答も、文字数比・重なりの検証で弾かない")
  func fillerHeavyResponseIsNotRejected() async throws {
    let spoken = "えーと えー あのー うーん まあ なんか えっと 明日は ん〜 あー 晴れ えーと かな"
    let stub = StubAIProvider(behavior: .respond("明日は晴れかな。"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: spoken, mode: .natural), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.source == .cloud)
    #expect(outcome.fallbackReason == nil)
    #expect(outcome.text == "明日は晴れかな。")
  }

  @Test(
    "TXT-02, #291: クラウドが残した感嘆・方言の短い形、英語の um（単位など）、引用の中は仕上げで変えない",
    arguments: [
      "えー、マジで？", "あー、なるほど。", "それはえーやん。", "厚さは 5 um です。", "Um, I think so.",
      "「えーと」と言った。", "えー！本当に？",
    ])
  func keepsWhatCloudLeft(_ response: String) async throws {
    let stub = StubAIProvider(behavior: .respond(response))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: response, mode: .natural), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.source == .cloud)
    #expect(outcome.text == response)
  }

  @Test("TXT-02, #291: Structured でフィラーだけだった行は行ごと除き、箇条書き・段落は保つ")
  func removesFillerOnlyLines() async throws {
    let response = "今日は休み。\nえーと\n明日は出社。\n\n- うーん\n- 予算\n- えっと、資料"
    let stub = StubAIProvider(behavior: .respond(response))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: response, mode: .structured), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "今日は休み。\n明日は出社。\n\n- 予算\n- 資料")
  }

  @Test("TXT-02, TXT-05, #291: 保護対象を含む行は、フィラーを除いて記号だけが残っても消さない")
  func keepsLinesWithProtectedTerms() async throws {
    let stub = StubAIProvider(behavior: .respond("* えっと\n資料"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: "* えっと 資料", mode: .structured, protectedTerms: ["*"]),
      consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "*\n資料")
  }

  @Test("TXT-02, #291: 仕上げで文字が残らなければ、仕上げる前の応答を使う")
  func keepsResponseWhenFinishingEmptiesIt() async throws {
    let stub = StubAIProvider(behavior: .respond("えーと、うーん"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: "えーと うーん", mode: .natural), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "えーと、うーん")
    #expect(outcome.source == .cloud)
  }

  @Test("TXT-02, TXT-05, #291: 記号に変えた語（保護対象）の中は仕上げで変えない")
  func keepsConvertedSymbolTerms() async throws {
    let stub = StubAIProvider(behavior: .respond("えっと、src/えーと/app を開く。"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(
        text: "えっと src/えーと/app を開く", mode: .natural, protectedTerms: ["src/えーと/app"]),
      consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "src/えーと/app を開く。")
  }

  @Test("CTX-01, #291: ターミナル向けでは、文の途中のフィラーと英語のフィラーを除かない")
  func commandStyleKeepsMidSentenceFillers() async throws {
    let stub = StubAIProvider(behavior: .respond("えーと git commit -m um"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: "えーと git commit -m um", mode: .natural, style: .command),
      consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "git commit -m um")
  }

  @Test("AC-16: 応答の前後の空白・改行を除いて返す")
  func trimsWhitespaceAroundResponse() async throws {
    let stub = StubAIProvider(behavior: .respond("\n 明日の会議は10時からです。\n\n"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "明日の会議は10時からです。")
    #expect(outcome.source == .cloud)
  }

  @Test("TXT-02: 整形後の文と整形前の発話を改行で並べた応答は、整形前の発話の行を除いて返す")
  func removesEchoedUtterance() async throws {
    let spoken = "クロードコードで書いた"
    let stub = StubAIProvider(behavior: .respond("Claude Codeで書いた。\n\(spoken)\n"))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      RefinementRequest(text: spoken, mode: .natural), consent: { .refinementGranted() },
      budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == "Claude Codeで書いた。")
    #expect(outcome.source == .cloud)
  }

  @Test(
    "TXT-02: 整形で変わらなかった応答・発話自体が複数行の場合は、行を除かない",
    arguments: [
      ("明日の会議", "明日の会議"),
      ("一行目\n二行目", "一行目\n二行目\n一行目"),
      // CRLF の空行しか残らない応答（整形で変わらなかった）は除かない
      ("明日の会議", "明日の会議\r\n\r\n"),
    ])
  func keepsUnchangedOrMultilineUtterance(_ spoken: String, _ response: String) {
    #expect(RefinementRouter.removingEchoedUtterance(response, utterance: spoken) == response)
  }

  @Test("AC-06: 同意がオフのときはプロバイダーを呼ばずローカル結果を返す")
  func skipsProviderWithoutConsent() async throws {
    let stub = StubAIProvider(behavior: .echo)
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { ConsentState() }, budget: nil, sensitivity: { .allowedInput })

    #expect(await stub.callCount == 0)
    #expect(
      outcome == RefinementOutcome(text: request.text, source: .localFallback(.consentNotGranted)))
  }

  @Test(
    "AC-16: プロバイダーの失敗時はローカル結果に退避し、理由を含める",
    arguments: AIProviderError.allCases.filter { $0 != .cancelled }
  )
  func fallsBackOnProviderFailure(_ error: AIProviderError) async throws {
    let stub = StubAIProvider(behavior: .fail(error))
    let router = try RefinementRouter(
      provider: stub, localRefiner: FixedLocalRefiner(text: "ローカル整形"))

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(
      outcome
        == RefinementOutcome(text: "ローカル整形", source: .localFallback(.providerFailed(error))))
  }

  @Test("AC-16: 検証失敗時はローカル結果に退避し、理由と使用量を含める")
  func fallsBackOnValidationFailure() async throws {
    let usage = TokenUsage(inputTokens: 20, outputTokens: 0)
    let stub = StubAIProvider(behavior: .respond("", usage: usage))
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(outcome.text == request.text)
    #expect(outcome.fallbackReason == .validationFailed(.empty))
    #expect(outcome.usage == usage)
  }

  @Test("AC-16: キャンセルに応じないプロバイダーでも上限時間で退避する", .timeLimit(.minutes(1)))
  func fallsBackOnTimeoutWithUncooperativeProvider() async throws {
    let provider = UncooperativeProvider()
    let router = try RefinementRouter(provider: provider, timeout: .milliseconds(50))

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(!provider.hasResponded)
    #expect(outcome.fallbackReason == .providerFailed(.timeout))
  }

  @Test(
    "AI-04: 失敗しても再送や別プロバイダーへの切り替えをせず、1回だけ送信する",
    arguments: [StubAIProvider.Behavior.fail(.networkUnavailable), .fail(.timeout), .respond("")]
  )
  func sendsOnlyOnce(_ behavior: StubAIProvider.Behavior) async throws {
    let stub = StubAIProvider(behavior: behavior)
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(await stub.callCount == 1)
    #expect(outcome.fallbackReason != nil)
    #expect(outcome.text == request.text)
  }

  @Test(
    "AC-16: キャンセルに応じないプロバイダーでも、呼び出し元のキャンセルで待たずに戻る", .timeLimit(.minutes(1)))
  func returnsOnCancellationWithUncooperativeProvider() async throws {
    let provider = UncooperativeProvider()
    // 上限時間で戻ったのではないとわかるよう、プロバイダーの応答より長くする
    let router = try RefinementRouter(provider: provider, timeout: .seconds(50))
    let request = request
    let task = Task {
      try await router.refine(
        request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })
    }
    await provider.waitUntilCalled()

    task.cancel()

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(!provider.hasResponded)
  }

  @Test(
    "AC-16: キャンセル済みなら同意の有無によらず送信も退避もしない",
    arguments: [ConsentState.refinementGranted(), ConsentState()])
  func doesNotSendWhenAlreadyCancelled(_ consent: ConsentState) async throws {
    let stub = StubAIProvider(behavior: .echo)
    let router = try RefinementRouter(provider: stub)
    let request = request
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await router.refine(
        request, consent: { consent }, budget: nil, sensitivity: { .allowedInput })
    }

    await #expect(throws: CancellationError.self) {
      try await task.value
    }
    #expect(await stub.callCount == 0)
  }

  @Test("AC-16: 上限時間が0以下なら作成を拒否する", arguments: [Duration.zero, .seconds(-1)])
  func rejectsNonPositiveTimeout(_ timeout: Duration) {
    #expect(throws: RefinementRouterError.nonPositiveTimeout) {
      try RefinementRouter(provider: StubAIProvider(), timeout: timeout)
    }
  }

  @Test("AC-16: 結果の文字列表現に本文を含めない")
  func redactsOutcomeText() {
    let outcome = RefinementOutcome(
      text: "秘密の整形結果", source: .localFallback(.consentNotGranted),
      usage: TokenUsage(inputTokens: 1, outputTokens: 2))
    let outputs = [
      String(describing: outcome),
      String(reflecting: outcome),
      String(describing: Mirror(reflecting: outcome).children.map(\.value)),
    ]

    for output in outputs {
      #expect(!output.contains("秘密の整形結果"))
    }
    #expect(String(describing: outcome).contains("length: 7"))
  }
}
