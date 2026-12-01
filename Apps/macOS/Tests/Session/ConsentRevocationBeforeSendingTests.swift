import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 送る直前の読み直しの後に同意の画面で撤回したら、ルーターの確認に反映して送らない（AC-06, #347）。
///
/// 整形（Claude・Sign in with ChatGPT・OpenAI API キー）と Edit Mode の送信部は、送る直前に保存先を読み直した後、
/// 入力先を判定し直してからルーターへ渡す。ここでは、その判定の間に同意の画面（`ConsentSettingsController`）が
/// 送信側と同じ保存先へ撤回を保存し、ルーターの確認（予約の前と、予約を待った後）がそれを読むことを確かめる。
/// 読み直した値を固定で渡していた間（#347 の前）は、この撤回を見ずに送っていた。
/// 予約を待った後の確認で撤回に気づいて予約を取り消すことは、ルーターのテスト
/// （`RefinementRouterBudgetTests`・`EditRouterTests`）と `EditModeCoordinatorTests` で確かめる。
/// 送信は数えるだけの送信部に置き換え、ネットワークに出ない。
@MainActor
struct ConsentRevocationBeforeSendingTests {
  private static let transcript = "えーと明日の会議は10時からです"
  private static let safeInput = SensitiveInputContext(
    secureField: .off, secureEventInput: .off, app: "com.example.editor")
  private nonisolated static let openAIModel = "test-openai-model"

  private let suite: TestDefaults
  private let database: UtterDatabase
  /// 送信側と同意の画面で共有する保存先（アプリでは `UtterApp.settingsStore`）
  private let store: AppSettingsStore

  init() throws {
    suite = try TestDefaults()
    database = try UtterDatabase.inMemory()
    store = AppSettingsStore(defaults: suite.defaults)
  }

  /// 2回目の判定（送る直前の読み直しの後、ルーターへ渡す直前）で、同意の画面から `scope` の撤回を保存する入力先
  ///
  /// 送信部が入力先をちょうど2回判定する（送る直前の読み直しと、ルーターへ渡す直前）ことを前提にしている。
  /// 判定の回数が変わったら撤回の位置を見直す（撤回が読み直しより前になると、直す前のコードでも通ってしまう）
  private func revokingOnSecondCheck(
    _ scope: ConsentScope
  ) -> @MainActor () -> SensitiveInputContext {
    let calls = CallCounter()
    let consentScreen = ConsentSettingsController(store: store)
    return {
      calls.count += 1
      if calls.count == 2 {
        // 送信側の読み直しの後に撤回する。保存に失敗したら撤回の前提が崩れるため、テストを失敗させる
        #expect(throws: Never.self) { try consentScreen.setGranted(false, for: scope) }
      }
      return Self.safeInput
    }
  }

  private func localBasic() -> String {
    LocalBasicRefiner().refine(RefinementRequest(text: Self.transcript, mode: .natural))
  }

  private struct Transports {
    let claude = CountingTransport()
    let plan = PlanStreamingTransport()
    let openAI = PlanStreamingTransport()

    var total: Int { claude.count + plan.count + openAI.count }
  }

  private func pipeline(
    _ settings: AppSettings, transports: Transports
  ) throws -> SessionRefinementPipeline {
    try store.save(settings)
    let database = database
    return SessionRefinementPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(),
      database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(
          apiKeyStore: keys, configuration: configuration, transport: transports.claude)
      },
      chatGPTAccount: ChatGPTAccountSession(
        store: StubChatGPTAccountStore.signedIn(planUsage: true),
        authClient: StubChatGPTAuthClient()),
      makeChatGPTProvider: { configuration, account in
        ChatGPTPlanProvider(
          account: account, configuration: configuration, transport: transports.plan)
      },
      openAIAPIKeyStore: StubAPIKeyStore(key: try? APIKey("sk-openai-test-secret")),
      makeOpenAIProvider: { configuration, apiKey in
        OpenAIProvider(
          apiKey: apiKey.value, configuration: configuration, transport: transports.openAI)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar)
  }

  /// 整形の送信先ごとの、送る条件がそろった設定と撤回する同意
  enum Destination: String, CaseIterable, Sendable {
    case claude
    case chatGPTSignIn
    case openAIAPIKey

    var settings: AppSettings {
      var settings = RefinementSettings.ready()
      switch self {
      case .claude:
        break
      case .chatGPTSignIn:
        settings.cloudRefinementProvider = .chatGPTSignIn
        settings.chatGPTRefinementModel = "test-plan-model"
        settings.consentState.grant(.transmission(.textRefinement(.chatGPT)))
      case .openAIAPIKey:
        settings.cloudRefinementProvider = .openAIAPIKey
        settings.openAIRefinementModel = ConsentRevocationBeforeSendingTests.openAIModel
        settings.consentState.grant(.transmission(.textRefinement(.chatGPT)))
        settings.priceTable = PriceTableSetting(
          currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 10, day: 1),
          prices: [
            ModelPriceSetting(
              model: ConsentRevocationBeforeSendingTests.openAIModel, inputPerMillionTokens: 1,
              outputPerMillionTokens: 2)
          ].compactMap { $0 })
      }
      return settings
    }

    /// 撤回する同意（送信先への整形の送信）
    var transmission: CloudTransmission {
      switch self {
      case .claude: .textRefinement(.claude)
      case .chatGPTSignIn, .openAIAPIKey: .textRefinement(.chatGPT)
      }
    }
  }

  @Test(
    "AC-06, #347: 整形の送る直前の読み直しの後に同意の画面で撤回したら、ルーターの確認で気づき、どこへも送らず推定費用も記録しない",
    arguments: Destination.allCases)
  func refinementRevokedAfterLastReadDoesNotSend(_ destination: Destination) async throws {
    let transports = Transports()
    let pipeline = try pipeline(destination.settings, transports: transports)

    let result = try await pipeline.refine(
      Self.transcript, frontmostApp: "com.example.editor",
      sensitivity: revokingOnSecondCheck(.transmission(destination.transmission)))

    #expect(
      result == SessionRefinementResult(text: localBasic(), route: .localOnly(.consentNotGranted)))
    #expect(transports.total == 0)
    // 予約を確定していない（予算を使う送信先でも、推定費用を記録しない）
    #expect(try MonthlyUsageStore(database: database).entries().isEmpty)
    #expect(store.consentMirror.current?.allows(destination.transmission) == false)
  }

  @Test("AC-06, #347: 撤回していなければ、同じ流れで送る（撤回のテストの前提）", arguments: Destination.allCases)
  func refinementWithoutRevocationSends(_ destination: Destination) async throws {
    let transports = Transports()
    let pipeline = try pipeline(destination.settings, transports: transports)

    let result = try await pipeline.refine(
      Self.transcript, frontmostApp: "com.example.editor", sensitivity: { Self.safeInput })

    #expect(result.route == .cloud)
    #expect(transports.total == 1)
  }

  // MARK: Edit Mode

  private func editPipeline(transport: CountingTransport) throws -> EditModeRequestPipeline {
    try store.save(RefinementSettings.readyForEdit())
    let database = database
    return EditModeRequestPipeline(
      settingsStore: store, apiKeyStore: RefinementSettings.apiKeyStore(),
      database: { database },
      makeProvider: { configuration, keys in
        ClaudeProvider(apiKeyStore: keys, configuration: configuration, transport: transport)
      },
      now: { RefinementSettings.now }, calendar: RefinementSettings.calendar)
  }

  private static func editRequest() throws -> EditRequest {
    let session = try EditSession(selection: "明日の会議は9時からです。")
    var consent = ConsentState()
    consent.grant(.transmission(.editSelection(.claude)))
    return EditRequest(
      try session.cloudTransmission(to: .claude, consent: consent), instruction: "10時に直して")
  }

  @Test("AC-06, #347: Edit Mode の送る直前の読み直しの後に同意の画面で撤回したら、ルーターの確認で気づき、送らず推定費用も記録しない")
  func editRevokedAfterLastReadDoesNotSend() async throws {
    let transport = CountingTransport()
    let pipeline = try editPipeline(transport: transport)
    let scope = ConsentScope.transmission(.editSelection(.claude))
    let context = revokingOnSecondCheck(scope)

    let result = try await pipeline.send(
      try Self.editRequest(), sensitivity: { SensitiveInputPolicy().decide(context()) })

    #expect(result == .outcome(EditOutcome(content: .notEdited(.consentNotGranted))))
    #expect(transport.count == 0)
    #expect(try MonthlyUsageStore(database: database).entries().isEmpty)
  }

  // MARK: 同意の写しと保存先

  @Test("#347: 同じ保存先（とそのコピー）での撤回は、送信側が読む同意の写しに届く")
  func sharedStoreDeliversRevocation() throws {
    try store.save(RefinementSettings.ready())
    let latest = store.consentMirror.latestConsent()
    #expect(latest().allows(.textRefinement(.claude)))

    // 同意の画面は保存先をコピーして持つ
    let copy = store
    try ConsentSettingsController(store: copy)
      .setGranted(false, for: .transmission(.textRefinement(.claude)))

    #expect(!latest().allows(.textRefinement(.claude)))
  }

  @Test("#347: 別に作った保存先での撤回は写しに届かない（同意の画面と送信側に同じ保存先を渡す理由）")
  func separateStoreDoesNotReachMirror() throws {
    try store.save(RefinementSettings.ready())
    let latest = store.consentMirror.latestConsent()

    try ConsentSettingsController(store: AppSettingsStore(defaults: suite.defaults))
      .setGranted(false, for: .transmission(.textRefinement(.claude)))

    #expect(latest().allows(.textRefinement(.claude)))
  }

  @Test("AC-06, #347: まだ読み書きしていない写しは未同意として読む")
  func emptyMirrorReadsAsNotGranted() {
    let latest = ConsentStateMirror().latestConsent()

    #expect(latest() == ConsentState())
  }
}

/// 呼ばれた回数を数える（メインスレッドから使う）
@MainActor
private final class CallCounter {
  var count = 0
}
