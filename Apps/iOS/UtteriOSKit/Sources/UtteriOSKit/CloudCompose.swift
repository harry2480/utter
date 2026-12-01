import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// Compose（iOS-11）。話した指示に従って、Claude に文章を作ってもらう（AC-06, AI-04, CTX-03）。
///
/// 送るのは指示の STT テキストと送信先だけで、入力欄の既存本文は送らない（CTX-03）。
/// 整形（`textRefinement`）とは別の Compose の同意（`compose`）で送り、整形の処理系の選択は見ない
/// （`ComposeTransmission` からしか送信の入力を作れない）。
///
/// 次の順で確かめ、どれかが欠ければ送信せずに理由を返す。端末内で代わりに文章を作らない。
/// 1. 整形用モデル名を使える（同じモデルで作る）
/// 2. Claude への Compose の送信に同意している（AC-06）
/// 3. API キーが保存されていて読み出せる（AC-12）
/// 4. 月次予算を設定していれば、予算上限を確かめられる（AI-04）。推定費用は整形と同じ今月の累計に入る
///
/// 送る直前には `ComposeRouter` が同意と機密入力の判定を確かめ直す。`AppSettingsStore` が `Sendable` でないため `@MainActor` から使う。
/// 統計の記録の口を渡すと、送ろうとした文章作成を Compose として記録する（AI-08）
@MainActor
public struct CloudCompose {
  /// 送信先のプロバイダーを作る。本番は `ClaudeProvider(apiKeyStore:configuration:)`、テストは Stub を返す
  public typealias MakeProvider =
    @Sendable (ClaudeProvider.Configuration, any APIKeyStore) -> any AIComposeProvider

  /// 応答の出力の上限（トークン）。文章の上限（`ComposeValidator.defaultMaximumLength` の 1,000 文字）に余裕を足した値。
  /// 予算の予約の見込みにも使う。整形の既定（4096）のままだと予約が大きすぎ、捨てる応答にも課金される（#276 の仮置き。実機で見直す）
  public static let maxOutputTokens = 2_048

  private let settingsStore: AppSettingsStore
  private let apiKeyStore: any APIKeyStore
  private let budgetSource: any CloudRefinementBudgetSource
  private let makeProvider: MakeProvider
  private let timeout: Duration
  private let date: @Sendable () -> Date
  private let sensitivity: @Sendable () -> SensitiveInputDecision
  private let usage: (any UsageEventRecording)?

  /// - Parameters: 意味は `CloudRevision` と同じ。同じ保存先・予算の記録先・統計の記録の口を渡す
  public init(
    settingsStore: AppSettingsStore,
    apiKeyStore: any APIKeyStore,
    budgetSource: any CloudRefinementBudgetSource,
    makeProvider: @escaping MakeProvider = { configuration, store in
      ClaudeProvider(apiKeyStore: store, configuration: configuration)
    },
    timeout: Duration = ComposeRouter.defaultTimeout,
    date: @escaping @Sendable () -> Date = { Date() },
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision =
      CloudRefinement.ownAppSensitivity(),
    usage: (any UsageEventRecording)? = nil
  ) {
    self.settingsStore = settingsStore
    self.apiKeyStore = apiKeyStore
    self.budgetSource = budgetSource
    self.makeProvider = makeProvider
    self.timeout = timeout > .zero ? timeout : ComposeRouter.defaultTimeout
    self.date = date
    self.sensitivity = sensitivity
    self.usage = usage
  }

  /// Compose を使えるか（本体アプリの状態に書く。送信はしない）
  public static func availability(
    settings: AppSettings, apiKeyStore: any APIKeyStore
  ) -> ComposeAvailability {
    guard settings.consentState.allows(.compose(.claude)) else { return .consentNotGranted }
    guard (try? apiKeyStore.load()) != nil else { return .apiKeyNotSet }
    return .available
  }

  /// 指示に従って文章を作る。
  ///
  /// - Throws: 呼び出し元の Task がキャンセルされた場合。キャンセルされたセッションの結果は使わない
  public func compose(_ instruction: String) async throws(CancellationError) -> CloudComposeOutcome
  {
    let settings = settingsStore.load()
    guard
      let configuration = try? ClaudeProvider.Configuration(
        model: settings.refinementModel, maxTokens: Self.maxOutputTokens)
    else {
      return .failed(.configurationUnavailable)
    }
    let provider = makeProvider(configuration, apiKeyStore)
    let transmission: ComposeTransmission
    do {
      transmission = try ComposeTransmission(
        instruction: instruction, to: provider.destination, consent: settings.consentState)
    } catch .transmissionNotConsented {
      return .failed(.consentNotGranted)
    } catch {
      return .failed(.unusableResponse)
    }
    // キーがなければ予算の予約も送信もしない。キーの値はここでは使わない（送信時にプロバイダーが読み出す）
    let hasKey: Bool
    do {
      hasKey = try apiKeyStore.load() != nil
    } catch {
      return .failed(.apiKeyUnavailable)
    }
    guard hasKey else { return .failed(.apiKeyNotSet) }
    guard let router = try? ComposeRouter(provider: provider, timeout: timeout) else {
      return .failed(.configurationUnavailable)
    }

    // 見込みの入力トークン数は、指示を整形のプロンプトに入れた長さで推定する。整形のプロンプトは Compose のプロンプトより長いため
    // 見込みは多め（安全側）になる。Compose のプロンプトを伸ばすときはこの前提を見直す。出力は `maxOutputTokens` で見込む
    let estimate = RefinementRequest(text: instruction, mode: .natural)
    let budget: CloudRefinementBudget?
    let latest: AppSettings
    switch try await CloudBudgetCheck.reserve(
      settings: settings, reload: { settingsStore.load() },
      begin: { settings in
        await budgetSource.begin(
          model: configuration.model, maxOutputTokens: configuration.maxTokens, request: estimate,
          settings: settings, at: date())
      })
    {
    case .ready(let ready, let reloaded):
      budget = ready
      latest = reloaded
    case .unavailable(let reason):
      return .failed(.budgetUnavailable(reason))
    }
    // 予算の確認を待つ間と、ルーターの中で予約を待つ間の撤回も反映するよう、同意状態の写しを渡す（#303）
    let consent = CloudRefinement.latestConsent(settingsStore.consentMirror)
    let priceTable: PriceTable?
    if let budget {
      priceTable = await budget.budget.guard.estimator.priceTable
    } else {
      priceTable = UsageStoreBudgetSource.priceTable(from: latest.priceTable)
    }
    let sent = CloudSendCapture()
    let outcome: ComposeOutcome
    do throws(CancellationError) {
      outcome = try await router.compose(
        ComposeRequest(transmission), consent: consent, budget: budget?.budget,
        sensitivity: sensitivity, didSend: { sent.capture($0) })
    } catch {
      // 送信後にキャンセルされても課金されている可能性があるため、推定費用は記録する
      await budget?.finish()
      recordUsage(nil, report: sent.report, model: configuration.model, priceTable: priceTable)
      throw error
    }
    await budget?.finish()
    recordUsage(outcome, report: sent.report, model: configuration.model, priceTable: priceTable)

    switch outcome.content {
    case .draft(let text): return .drafted(text)
    case .notComposed(let reason): return .failed(RefinementNotice(composeFailure: reason))
    }
  }

  /// 送ろうとした文章作成を統計に記録する（AI-08）。送らずに終えたもの（同意の撤回・機密入力）は記録しない
  private func recordUsage(
    _ outcome: ComposeOutcome?, report: CloudSendReport?, model: String, priceTable: PriceTable?
  ) {
    guard let usage else { return }
    let result: UsageEvent.Outcome
    switch outcome?.content {
    case nil:
      guard report != nil else { return }
      result = .cancelled
    case .draft?:
      result = .succeeded
    case .notComposed(let reason)?:
      guard let failure = UsageEvent.Failure(reason) else { return }
      result = .failed(failure)
    }
    usage.record(
      .cloudSend(
        purpose: .compose, destination: .claude, model: model, at: date(), report: report,
        outcome: result, priceTable: priceTable))
  }
}

/// Compose の結果。本文は作った文章だけを持つ
public enum CloudComposeOutcome: Hashable, Sendable {
  /// 作った文章（下書き）
  case drafted(String)
  /// 作れなかった理由
  case failed(RefinementNotice)
}

// 下書きをログに出さないよう、文字列表現とリフレクションには種類と文字数だけを出す。
extension CloudComposeOutcome: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .drafted(let text): "CloudComposeOutcome.drafted(length: \(text.count))"
    case .failed(let notice): "CloudComposeOutcome.failed(\(notice))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
