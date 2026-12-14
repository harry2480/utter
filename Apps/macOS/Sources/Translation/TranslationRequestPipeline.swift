import Foundation
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳の送信（2.8節 TRN-07・08, AC-06, AI-04, AI-05, AI-08, CTX-03, #441）。
///
/// 送るたびに保存済みの最新の設定を読み、次がすべてそろったときだけ、`TranslationRouter` 経由で Claude へ1回だけ送る。
/// どれかが欠ければ送らず、理由を返す。
/// 1. Claude への翻訳の送信（`.translation`）に同意している（AC-06。整形・Edit Mode・質問の同意では送らない。
///    同意の画面が保存した最新の値を読み、`AIStreamingSender` が予約の前と送る直前にも確かめる）
/// 2. Claude API キーが保存されていて読み出せる（整形・Edit Mode と同じ保存先。値はここでは使わず、送信時にプロバイダーが読み出す）
/// 3. 入力先が機密入力でない（7章。判定できなければ送らない）
/// 4. 予算上限を確かめられる（AI-04, AI-05。整形と同じ月次予算・単価表・今月の累計から `BudgetGuard` を作る）
///
/// 整形の処理系（Local Basic / クラウド AI / ChatGPT）の選択は見ない（翻訳は Claude への送信が前提で、同意を別に求めるため）。
/// モデル名は、翻訳の AI モデル（TRN-16）が「高速」なら整形用モデル名（AI-07）、「高精度」なら高精度のモデル名を、送るたびに読んで使う。
/// 予算の予約・推定費用・統計は、そのモデルの単価で求める。推定費用は整形と同じ累計に記録する。
/// 送るのは原文・言語・トーン・スタイル区分・辞書語だけで、bundle ID・URL・ウィンドウタイトルは送らない（CTX-03）。
/// 推定費用の累計を保存できなかった（`BudgetGuard.hasPersistenceFailure`）後は、アプリを起動し直すまで送らない（安全側）。
/// 統計の記録の口（`UsageEventRecording`）を渡すと、送った翻訳（止めたもの・予算超過で送らなかったものを含む）の
/// モデル・トークン数・推定費用・結果の区分を記録する（AI-08）。原文・訳案は記録しない（TRN-11）。
@MainActor
final class TranslationRequestPipeline: TranslationRequestSending {
  /// 送信先を作る。本番は `ClaudeProvider(apiKeyStore:configuration:)`、テストは Stub の送信先を使う
  typealias MakeProvider =
    @Sendable (ClaudeProvider.Configuration, any APIKeyStore) -> any AIStreamingProvider

  private let settingsStore: AppSettingsStore
  private let apiKeyStore: any APIKeyStore
  private let database: @MainActor () async throws -> UtterDatabase
  private let makeProvider: MakeProvider
  private let builder: TranslationPromptBuilder
  private let timeouts: AIStreamingSender.Timeouts
  private let now: @Sendable () -> Date
  private let calendar: Calendar
  private let usage: (any UsageEventRecording)?
  /// 推定費用の累計を保存できなかったか。一度でも失敗したら、以降は送らない
  private var hasUsagePersistenceFailure = false
  /// 前の送信の確定（予約の確定・費用の保存）を待つ Task。訳し直しで前の送信を止めてすぐ次を送っても、
  /// 前の費用が累計に入ってから次の予算を判定する（AI-04。予約は `BudgetGuard` ごとにしか残らないため）
  private var previousSend: Task<Void, Never>?

  /// - Parameters:
  ///   - settingsStore: 翻訳の設定・モデル名・予算・同意の保存先。設定画面・同意の画面と同じものを渡す
  ///   - apiKeyStore: Claude API キーの保存先。API キーの画面と同じものを渡す
  ///   - database: 辞書と推定費用の累計を保存するデータベース（整形と同じもの）
  ///   - builder: プロンプトの組み立て。テストでは区切りの印を固定したものを渡す
  ///   - timeouts: 応答待ちの上限時間
  ///   - now: 実時刻（費用を計上する月の判定）
  ///   - calendar: 費用を計上する月の判定に使う暦
  ///   - usage: 使用量と費用の統計の記録の口（AI-08）。`nil` なら記録しない
  init(
    settingsStore: AppSettingsStore,
    apiKeyStore: any APIKeyStore,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    makeProvider: @escaping MakeProvider = { configuration, store in
      ClaudeProvider(apiKeyStore: store, configuration: configuration)
    },
    builder: TranslationPromptBuilder = TranslationPromptBuilder(),
    timeouts: AIStreamingSender.Timeouts = .default,
    now: @escaping @Sendable () -> Date = { Date() },
    calendar: Calendar = .current,
    usage: (any UsageEventRecording)? = nil
  ) {
    self.settingsStore = settingsStore
    self.apiKeyStore = apiKeyStore
    self.database = database
    self.makeProvider = makeProvider
    self.builder = builder
    self.timeouts = timeouts
    self.now = now
    self.calendar = calendar
    self.usage = usage
  }

  func preferences() -> TranslationPreferences {
    settingsStore.load().translationPreferences
  }

  func rememberTarget(_ language: TextLanguage) {
    // ほかの画面の保存を上書きしないよう、保存の直前に最新を読む
    var settings = settingsStore.load()
    guard settings.translationPreferences.lastTarget != language.rawValue else { return }
    settings.translationPreferences.lastTarget = language.rawValue
    // 保存できなくても翻訳は続ける（次回の初期値が変わらないだけ）
    try? settingsStore.save(settings)
  }

  func rememberSituation(_ situation: String) {
    // ほかの画面の保存を上書きしないよう、保存の直前に最新を読む
    var settings = settingsStore.load()
    guard settings.translationPreferences.rememberSituation(situation) else { return }
    // 保存できなくても翻訳は続ける（候補に出ないだけ）
    try? settingsStore.save(settings)
  }

  func rememberKeyPhrasesExpanded(_ expanded: Bool) {
    // ほかの画面の保存を上書きしないよう、保存の直前に最新を読む
    var settings = settingsStore.load()
    guard settings.translationPreferences.keyPhrasesExpanded != expanded else { return }
    settings.translationPreferences.keyPhrasesExpanded = expanded
    // 保存できなくても翻訳は続ける（次回の開閉の初期値が変わらないだけ）
    try? settingsStore.save(settings)
  }

  func rememberAdjustOptions(_ options: TranslationAdjustOptions) {
    // ほかの画面の保存を上書きしないよう、保存の直前に最新を読む
    var settings = settingsStore.load()
    guard TranslationAdjustOptions(settings.translationPreferences) != options else { return }
    options.apply(to: &settings.translationPreferences)
    // 保存できなくても翻訳は続ける（パネルの表示だけ変わり、次の翻訳は保存済みの値を使う）
    try? settingsStore.save(settings)
  }

  func context(forApp app: String?) async -> TranslationContext {
    let settings = settingsStore.load()
    let style: RefinementStyle? =
      settings.translationPreferences.usesAppStyle
      ? settings.contextStyleResolver.app.style(forBundleID: app) : nil
    return TranslationContext(style: style, dictionaryTerms: await dictionaryTerms())
  }

  private func dictionaryTerms() async -> [String] {
    guard let database = try? await database() else { return [] }
    return await Task.detached {
      guard let contents = try? DictionaryStore(database: database).contents(),
        let dictionary = try? DictionaryEditorModel.dictionary(from: contents)
      else { return [] }
      var seen: Set<String> = []
      return dictionary.terms.map(\.spelling).filter { seen.insert($0).inserted }
    }.value
  }

  func send(
    _ request: TranslationRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision
  ) async -> TranslationSendStart {
    await previousSend?.value
    // 前の送信を待つ間にパネルを閉じた・次の翻訳を始めたなら送らない
    guard !Task.isCancelled else { return .unavailable(.failed) }
    let settings = settingsStore.load()
    guard !hasUsagePersistenceFailure else { return .unavailable(.budgetUnavailable) }
    let model = settings.translationPreferences.resolvedModel(
      refinementModel: settings.refinementModel)
    guard let configuration = try? ClaudeProvider.Configuration(model: model)
    else { return .unavailable(.cloudUnavailable) }
    let provider = makeProvider(configuration, apiKeyStore)
    let consent = ConsentSettingsController(store: settingsStore).currentConsent()
    guard provider.destination == request.destination,
      consent.allows(request.transmission)
    else { return .unavailable(.consentNotGranted) }
    // キーがなければ予算の確認も送信もしない
    do throws(APIKeyStoreError) {
      guard try apiKeyStore.load() != nil else { return .unavailable(.apiKeyNotSet) }
    } catch {
      return .unavailable(.apiKeyUnavailable)
    }
    guard sensitivity().allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    guard
      let budget = await makeBudget(
        settings: settings, configuration: configuration, request: request)
    else { return .unavailable(.budgetUnavailable) }
    // 統計の推定費用に使う単価表（予算の判定と同じもの）は、送る前に読んでおく
    let priceTable = await budget.guard.estimator.priceTable
    // 予算・単価表を読む間にパネルを閉じた・次の翻訳を始めたなら、送信を始めない（閉じた後に送らない）
    guard !Task.isCancelled else { return .unavailable(.failed) }

    // 予算の確認を待つ間の撤回・入力先の変化も反映するよう、保存先を読み直して同意の写しを最新にし、入力先を判定し直す。
    // 同意は写しを読むクロージャで渡し、予約を待つ間に同意の画面で撤回しても、送る直前の確認に反映する（#347）。
    // 入力先はメインスレッドでしか読めないため、ここで判定した値を渡す。予約の間（BudgetGuard への1回の切り替え）の
    // 入力先の変化は、ここでの判定までしか反映しない（Edit Mode と同じ）
    _ = settingsStore.load()
    let latestConsent = settingsStore.consentMirror.latestConsent()
    let decision = sensitivity()
    guard decision.allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    let router = TranslationRouter(
      sender: AIStreamingSender(provider: provider, timeouts: timeouts), builder: builder)
    let sent = CloudSendCapture()
    // 送信の処理が終わった（送った・送らなかった）合図。読む側が止めた後も、費用の確定を待ってから統計を記録する
    let (finished, finishedSignal) = AsyncStream<Void>.makeStream()
    let settled = Task { for await _ in finished {} }
    let budgetGuard = budget.guard
    previousSend = Task { [weak self] in
      await settled.value
      if await budgetGuard.hasPersistenceFailure {
        self?.hasUsagePersistenceFailure = true
      }
    }
    let events = router.translate(
      request, consent: latestConsent, budget: budget, sensitivity: { decision },
      didSend: { sent.capture($0) }, didFinish: { finishedSignal.finish() })
    return .started(
      recording(
        events, sent: sent, settled: settled, budgetGuard: budget.guard,
        model: configuration.model, priceTable: priceTable))
  }

  /// 届いた出来事をそのまま返し、終わったときに統計を記録する（AI-08）。読む側が止めたら元の並びも止める
  private func recording(
    _ events: StoppableAsyncStream<TranslationEvent>, sent: CloudSendCapture,
    settled: Task<Void, Never>, budgetGuard: BudgetGuard, model: String, priceTable: PriceTable
  ) -> StoppableAsyncStream<TranslationEvent> {
    StoppableAsyncStream(
      AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
        let task = Task { @MainActor [weak self] in
          var last: TranslationEvent?
          for await event in events {
            last = event
            continuation.yield(event)
          }
          // 止めたときは並びが先に終わるため、送信の結果（`didSend` の費用）が確定するまで待つ
          await settled.value
          await self?.finishSending(
            last, sent: sent, budgetGuard: budgetGuard, model: model, priceTable: priceTable)
          continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
      })
  }

  private func finishSending(
    _ last: TranslationEvent?, sent: CloudSendCapture, budgetGuard: BudgetGuard, model: String,
    priceTable: PriceTable
  ) async {
    if await budgetGuard.hasPersistenceFailure {
      hasUsagePersistenceFailure = true
    }
    guard let usage,
      let outcome = Self.usageOutcome(last, sent: sent.report != nil)
    else { return }
    usage.record(
      .cloudSend(
        purpose: .translation, destination: .claude, model: model, at: now(),
        report: sent.report, outcome: outcome, priceTable: priceTable))
  }

  /// 統計の結果の区分。送らずに終えた（同意・機密入力・文字数の上限など）なら `nil`（記録しない）。
  /// 予算超過で送らなかったものは記録する（整形・Edit Mode と同じ）
  static func usageOutcome(_ last: TranslationEvent?, sent: Bool) -> UsageEvent.Outcome? {
    switch last {
    case .finished?:
      return .succeeded
    case .failed(.stream(.provider(let error)))?:
      guard sent || error == .budgetExceeded || error == .budgetUnverifiable else { return nil }
      return .failed(UsageEvent.Failure(error))
    case .failed(.stream(.truncated))?, .failed(.stream(.refused))?:
      return .failed(.invalidResponse)
    case .failed(.validation)?:
      return .failed(.validationFailed)
    case .failed?:
      return nil
    case .partial?, nil:
      // 届き終わる前に止めた。送った後なら取り消しとして記録する
      return sent ? .cancelled : nil
    }
  }

  /// 今月の予算判定に使う `BudgetGuard` を、保存済みの累計から作る（AI-04, AI-05。整形と同じ）。
  /// 予算・単価表が未設定、通貨が一致しない、累計を読めない場合は `nil`（送らない）
  private func makeBudget(
    settings: AppSettings, configuration: ClaudeProvider.Configuration,
    request: TranslationRequest
  ) async -> RefinementBudget? {
    guard
      let cost = try? CloudCostBridge.configuration(
        for: settings, at: now(), in: calendar, sending: true),
      let database = try? await database()
    else { return nil }
    let usageStore = MonthlyUsageStore(database: database)
    guard
      let budgetGuard = try? await Task.detached(operation: {
        try CloudCostBridge.makeBudgetGuard(configuration: cost, usageStore: usageStore)
      }).value
    else { return nil }
    return RefinementBudget(
      guard: budgetGuard, model: configuration.model,
      expectedUsage: Self.expectedUsage(for: request, maxOutputTokens: configuration.maxTokens),
      month: cost.month)
  }

  /// 送信前に予約する見込みの使用量。少なめに見積もらないよう、入力はプロンプトのバイト数（1トークン1バイト以上）に
  /// 余裕を足し、出力は上限（max_tokens）にする（整形・Edit Mode と同じ見積もり方）。
  /// キーフレーズを求める依頼では、書き方の指示がプロンプトに、キーフレーズの分（TRN-15）が上限に入るため、その分も予約する
  static func expectedUsage(for request: TranslationRequest, maxOutputTokens: Int) -> TokenUsage {
    let (messages, _) = TranslationPromptBuilder().messages(request)
    let promptBytes =
      messages.system.utf8.count + messages.messages.reduce(0) { $0 + $1.content.utf8.count }
    return TokenUsage(
      inputTokens: promptBytes + 64, outputTokens: messages.maxTokens ?? maxOutputTokens)
  }
}
