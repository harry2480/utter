import Foundation
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 本体アプリの「翻訳」タブから Claude へ送る（iTRN-01〜03・06・07）。
///
/// 訳す・言い直す・戻し訳（`TranslationRouter`）と続きの質問（`TranslationFollowUpRouter`）のどれも、操作1回につき1回だけ送る。
/// 次の順で確かめ、どれかが欠ければ送らずに理由を返す。失敗しても自動で送り直さない（TRN-07）。
/// 1. 翻訳のモデル名（調整の「AI モデル」, TRN-16）を使える
/// 2. 翻訳への同意（`.translation`。整形・Compose の同意では送らない, AC-06）
/// 3. API キーが保存されていて読み出せる
/// 4. 月次予算を設定していれば、予算上限を確かめられる（AI-04。整形と同じ予算の台帳を使う）
///
/// 送る直前には、ルーターが同意と機密入力の判定を確かめ直す。iOS では入力先のアプリが分からないため、
/// 判定は本体アプリ自身で行い、スタイル区分は送らない（iTRN-03）。
/// 統計の記録の口を渡すと、送った翻訳・質問のモデル・トークン数・推定費用・結果の区分を記録する（AI-08）。原文・訳案・質問は記録しない。
/// `AppSettingsStore` が `Sendable` でないため、`@MainActor` から使う。
@MainActor
public final class CloudTranslation {
  /// 送信先を作る。本番は `ClaudeProvider(apiKeyStore:configuration:)`、テストは Stub の送信先を使う
  public typealias MakeProvider =
    @Sendable (ClaudeProvider.Configuration, any APIKeyStore) -> any AIStreamingProvider

  private let settingsStore: AppSettingsStore
  private let apiKeyStore: any APIKeyStore
  private let budgetSource: any CloudRefinementBudgetSource
  private let makeProvider: MakeProvider
  private let timeouts: AIStreamingSender.Timeouts
  private let date: @Sendable () -> Date
  private let sensitivity: @Sendable () -> SensitiveInputDecision
  private let usage: (any UsageEventRecording)?
  private let makeNonce: @Sendable () -> String
  /// 前の送信の後始末（予算の記録・統計）を待つ Task。止めてすぐ次を送っても、前の費用が台帳に入ってから次の予算を判定する
  private var previousSend: Task<Void, Never>?

  /// - Parameters:
  ///   - settingsStore: 翻訳の設定・モデル名・予算・同意の保存先。設定画面・同意の画面と同じものを渡す
  ///   - apiKeyStore: Claude API キーの保存先（整形と同じ）
  ///   - budgetSource: 予算の確認と推定費用の記録（整形と同じもの）
  ///   - timeouts: 応答待ちの上限時間
  ///   - date: 実時刻。費用を計上する月を決める
  ///   - sensitivity: 送る前と送る直前に呼ぶ入力先の判定。本番は本体アプリ自身の判定
  ///   - usage: 使用量と費用の統計の記録の口（AI-08）。`nil` なら記録しない
  ///   - makeNonce: プロンプトの区切りの印を作る。テストでは固定した印を渡す
  public init(
    settingsStore: AppSettingsStore,
    apiKeyStore: any APIKeyStore,
    budgetSource: any CloudRefinementBudgetSource,
    makeProvider: @escaping MakeProvider = { configuration, store in
      ClaudeProvider(apiKeyStore: store, configuration: configuration)
    },
    timeouts: AIStreamingSender.Timeouts = .default,
    date: @escaping @Sendable () -> Date = { Date() },
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision =
      CloudRefinement.ownAppSensitivity(),
    usage: (any UsageEventRecording)? = nil,
    makeNonce: @escaping @Sendable () -> String = RefinementPromptBuilder.randomNonce
  ) {
    self.settingsStore = settingsStore
    self.apiKeyStore = apiKeyStore
    self.budgetSource = budgetSource
    self.makeProvider = makeProvider
    self.timeouts = timeouts
    self.date = date
    self.sensitivity = sensitivity
    self.usage = usage
    self.makeNonce = makeNonce
  }

  /// 保存済みの翻訳の設定
  public func preferences() -> TranslationPreferences {
    settingsStore.load().translationPreferences
  }

  /// 翻訳の設定を書き換えて保存する。ほかの画面の保存を上書きしないよう、保存の直前に最新を読む。
  /// 保存できなくても翻訳は続ける（次回の初期値が変わらないだけ）
  public func updatePreferences(_ change: (inout TranslationPreferences) -> Void) {
    var settings = settingsStore.load()
    let before = settings.translationPreferences
    change(&settings.translationPreferences)
    guard settings.translationPreferences != before else { return }
    try? settingsStore.save(settings)
  }

  /// 訳す・言い直す・戻し訳を1回送る
  public func translate(_ request: TranslationRequest) async -> CloudTranslationStart<
    TranslationEvent
  > {
    let builder = TranslationPromptBuilder(makeNonce: makeNonce)
    let (messages, _) = builder.messages(request)
    return await start(
      transmission: request.transmission, destination: request.destination,
      purpose: .translation, messages: messages,
      send: { sender, consent, budget, sensitivity, didSend, didFinish in
        TranslationRouter(sender: sender, builder: builder).translate(
          request, consent: consent, budget: budget, sensitivity: sensitivity,
          didSend: didSend, didFinish: didFinish)
      },
      outcome: Self.usageOutcome)
  }

  /// 訳案について続けて質問する（TRN-17）
  public func askFollowUp(_ request: TranslationFollowUpRequest) async -> CloudTranslationStart<
    TranslationFollowUpEvent
  > {
    let builder = TranslationFollowUpPromptBuilder(makeNonce: makeNonce)
    let (messages, _) = builder.build(request)
    return await start(
      transmission: request.transmission, destination: request.destination,
      purpose: .translationFollowUp, messages: messages,
      send: { sender, consent, budget, sensitivity, didSend, didFinish in
        TranslationFollowUpRouter(sender: sender, builder: builder).ask(
          request, consent: consent, budget: budget, sensitivity: sensitivity,
          didSend: didSend, didFinish: didFinish)
      },
      outcome: Self.usageOutcome)
  }

  /// 送る前と送った後の後始末が終わるまで待つ（テスト用）
  public func waitForPreviousSend() async {
    await previousSend?.value
  }

  private typealias Send<Event: Sendable> =
    @Sendable (
      AIStreamingSender, @escaping @Sendable () -> ConsentState, RefinementBudget?,
      @escaping @Sendable () -> SensitiveInputDecision,
      @escaping @Sendable (CloudSendReport) -> Void, @escaping @Sendable () -> Void
    ) -> StoppableAsyncStream<Event>

  private func start<Event: Sendable>(
    transmission: CloudTransmission, destination: CloudAIProviderKind,
    purpose: UsageEvent.Purpose, messages: AIMessagesRequest,
    send: Send<Event>, outcome: @escaping @Sendable (Event?, Bool) -> UsageEvent.Outcome?
  ) async -> CloudTranslationStart<Event> {
    // 予算を確かめる前に、この送信を処理中として登録する。次の送信は、この送信の予約が返る（後始末が終わる）まで待つ。
    // 止めた直後の送り直しが、返る前の予約のために予算の確認で断られないようにする
    let previous = previousSend
    let (done, doneSignal) = AsyncStream<Void>.makeStream()
    previousSend = Task {
      await previous?.value
      for await _ in done {}
    }
    // 送り始めずに戻るときは、ここで処理中を終える。送り始めたら後始末の最後で終える
    var handedOff = false
    defer { if !handedOff { doneSignal.finish() } }
    await previous?.value
    // 前の送信の後始末を待つ間に止められたら、送らない
    guard !Task.isCancelled else { return .unavailable(.cancelled) }
    let settings = settingsStore.load()
    let model = settings.translationPreferences.resolvedModel(
      refinementModel: settings.refinementModel)
    guard let configuration = try? ClaudeProvider.Configuration(model: model) else {
      return .unavailable(.configurationUnavailable)
    }
    let provider = makeProvider(configuration, apiKeyStore)
    guard provider.destination == destination,
      settings.consentState.allows(transmission)
    else { return .unavailable(.consentNotGranted) }
    // キーがなければ予算の確認も送信もしない。キーの値はここでは使わない（送信時にプロバイダーが読み出す）
    do {
      guard try apiKeyStore.load() != nil else { return .unavailable(.apiKeyNotSet) }
    } catch {
      return .unavailable(.apiKeyUnavailable)
    }
    // 見込みの入力トークン数は、送るプロンプトの全体から推定する（少なめに見積もらない）
    let promptText = ([messages.system] + messages.messages.map(\.content)).joined(separator: "\n")
    let estimate = RefinementRequest(text: promptText, mode: .natural)
    let maxOutputTokens = messages.maxTokens ?? configuration.maxTokens
    let budget: CloudRefinementBudget?
    let latest: AppSettings
    do throws(CancellationError) {
      switch try await CloudBudgetCheck.reserve(
        settings: settings, reload: { settingsStore.load() },
        begin: { [budgetSource, date] settings in
          await budgetSource.begin(
            model: configuration.model, maxOutputTokens: maxOutputTokens, request: estimate,
            settings: settings, at: date())
        })
      {
      case .ready(let ready, let reloaded):
        // 予算の確認を待つ間に止められたら、予約を返して送らない（ルーターは取り消しを見ずに送り始めるため）
        guard !Task.isCancelled else {
          await ready?.finish()
          return .unavailable(.cancelled)
        }
        budget = ready
        latest = reloaded
      case .unavailable(let reason):
        return .unavailable(.budgetUnavailable(reason))
      }
    } catch {
      return .unavailable(.cancelled)
    }
    // 予算の確認を待つ間と、ルーターの中で予約を待つ間の撤回も反映するよう、同意状態の写しを渡す（#303）
    let consent = CloudRefinement.latestConsent(settingsStore.consentMirror)
    // 統計の推定費用の単価表（AI-08）。予算があれば予算の台帳と同じ単価表、なければ送る直前の設定の単価表
    let priceTable: PriceTable?
    if let budget {
      priceTable = await budget.budget.guard.estimator.priceTable
    } else {
      priceTable = UsageStoreBudgetSource.priceTable(from: latest.priceTable)
    }
    // 単価表を待つ間に止められたら、予約を返して送らない。ここから先はルーターを起こすまで待たない
    guard !Task.isCancelled else {
      await budget?.finish()
      return .unavailable(.cancelled)
    }
    let sent = CloudSendCapture()
    // 送信の処理が終わった（送った・送らなかった）合図。読む側が止めた後も、予約の確定を待ってから記録する
    let (finished, finishedSignal) = AsyncStream<Void>.makeStream()
    let settled = Task { for await _ in finished {} }
    let events = send(
      AIStreamingSender(provider: provider, timeouts: timeouts), consent, budget?.budget,
      sensitivity, { sent.capture($0) }, { finishedSignal.finish() })
    let (stream, continuation) = AsyncStream.makeStream(
      of: Event.self, bufferingPolicy: .bufferingNewest(1))
    // 届いた出来事をそのまま渡す。読む側が止めたら、元の並びを読むのをやめて通信を止める
    let reader = Task { () -> Event? in
      var last: Event?
      for await event in events {
        last = event
        continuation.yield(event)
      }
      continuation.finish()
      return last
    }
    continuation.onTermination = { _ in reader.cancel() }
    let usage = usage
    let date = date
    let modelName = configuration.model
    // 後始末は読む側が止めても続ける（止めた後も課金されている可能性があるため、推定費用を記録する）
    handedOff = true
    Task {
      defer { doneSignal.finish() }
      let last = await reader.value
      // 止めたときは並びが先に終わるため、送信の結果（`didSend` の費用）が確定するまで待つ
      await settled.value
      await budget?.finish()
      guard let usage, let result = outcome(last, sent.report != nil) else { return }
      usage.record(
        .cloudSend(
          purpose: purpose, destination: .claude, model: modelName, at: date(),
          report: sent.report, outcome: result, priceTable: priceTable))
    }
    return .started(StoppableAsyncStream(stream))
  }
}

extension CloudTranslation {
  /// 翻訳の統計の結果の区分。送らずに終えた（同意・機密入力・文字数の上限など）なら `nil`（記録しない）。
  /// 予算超過で送らなかったものは記録する（macOS の翻訳・整形と同じ）
  nonisolated static func usageOutcome(_ last: TranslationEvent?, sent: Bool)
    -> UsageEvent.Outcome?
  {
    switch last {
    case .finished?:
      return .succeeded
    case .failed(.stream(let failure))?:
      return streamOutcome(failure, sent: sent)
    case .failed(.validation)?:
      return .failed(.validationFailed)
    case .failed(.request)?:
      return nil
    case .partial?, nil:
      // 届き終わる前に止めた。送った後なら取り消しとして記録する
      return sent ? .cancelled : nil
    }
  }

  /// 続きの質問の統計の結果の区分（翻訳と同じ考え方）
  nonisolated static func usageOutcome(_ last: TranslationFollowUpEvent?, sent: Bool)
    -> UsageEvent.Outcome?
  {
    switch last {
    case .finished?:
      return .succeeded
    case .failed(.stream(let failure))?:
      return streamOutcome(failure, sent: sent)
    case .failed(.emptyAnswer)?:
      return .failed(.invalidResponse)
    case .failed(.request)?:
      return nil
    case .partial?, nil:
      return sent ? .cancelled : nil
    }
  }

  private nonisolated static func streamOutcome(_ failure: AIStreamFailure, sent: Bool)
    -> UsageEvent.Outcome?
  {
    switch failure {
    case .provider(let error):
      guard sent || error == .budgetExceeded || error == .budgetUnverifiable else { return nil }
      return .failed(UsageEvent.Failure(error))
    case .truncated, .refused:
      return .failed(.invalidResponse)
    default:
      return nil
    }
  }
}

/// 送り始めた結果
public enum CloudTranslationStart<Event: Sendable>: Sendable {
  /// 送り始めた。並びを止めると通信を止める
  case started(StoppableAsyncStream<Event>)
  /// 送らなかった理由
  case unavailable(CloudTranslationUnavailable)
}

/// 送る前に分かった、送らなかった理由（TRN-08）。本文は持たない
public enum CloudTranslationUnavailable: Hashable, Sendable {
  /// 翻訳のモデル名を使えない
  case configurationUnavailable
  /// 翻訳への同意がない（AC-06）
  case consentNotGranted
  /// API キーが保存されていない
  case apiKeyNotSet
  /// API キーを読み出せない
  case apiKeyUnavailable
  /// 予算上限を確かめられない（AI-04）
  case budgetUnavailable(CloudBudgetUnavailableReason)
  /// 予算を確かめている間に取り消された
  case cancelled
}
