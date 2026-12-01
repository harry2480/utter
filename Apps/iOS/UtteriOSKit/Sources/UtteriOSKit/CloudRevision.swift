import Foundation
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 挿入前の結果を、声の指示で Claude に書き換えてもらう（iOS-04, AC-06, AI-04）。
///
/// 書き換えるのは、利用者が今話して整形した自分の文章（共有結果の本文）だけで、入力欄の既存の本文は送らない（CTX-03）。
/// 自分の発話を整形のために送るのと同じ範囲のため、整形（`textRefinement`）への同意で送る
/// （`OwnUtteranceRevisionTransmission` からしか送信の入力を作れない）。声の指示は書き換え方としてだけ扱う（TXT-04 の例外）。
///
/// 次の順で確かめ、どれかが欠ければ送信せずに理由を返す。端末内で代わりに書き換えることはしない。
/// 1. 整形用モデル名を使える
/// 2. Claude への整形の送信に同意している（AC-06）
/// 3. API キーが保存されていて読み出せる（AC-12）
/// 4. 月次予算を設定していれば、予算上限を確かめられる（AI-04）。未設定なら上限なしで送る。
///    確かめている間に月次予算・単価表が変わったときの扱いは整形と同じ（`CloudBudgetCheck`）
///
/// 送信の直前には `EditRouter` が同意と機密入力の判定を確かめ直す。
/// `AppSettingsStore` が `Sendable` でないため、`@MainActor` から使う。
/// 統計の記録の口を渡すと、送ろうとした書き換えを Edit として記録する（AI-08。推定費用の扱いは `CloudRefinement` と同じ）。
@MainActor
public struct CloudRevision {
  /// 送信先のプロバイダーを作る。本番は `ClaudeProvider(apiKeyStore:configuration:)`、テストは Stub を返す
  public typealias MakeProvider =
    @Sendable (ClaudeProvider.Configuration, any APIKeyStore) -> any AIEditProvider

  private let settingsStore: AppSettingsStore
  private let apiKeyStore: any APIKeyStore
  private let budgetSource: any CloudRefinementBudgetSource
  private let makeProvider: MakeProvider
  private let timeout: Duration
  private let date: @Sendable () -> Date
  private let sensitivity: @Sendable () -> SensitiveInputDecision
  private let usage: (any UsageEventRecording)?

  /// - Parameters: 意味は `CloudRefinement` と同じ。同じ保存先・予算の記録先・統計の記録の口を渡す
  public init(
    settingsStore: AppSettingsStore,
    apiKeyStore: any APIKeyStore,
    budgetSource: any CloudRefinementBudgetSource,
    makeProvider: @escaping MakeProvider = { configuration, store in
      ClaudeProvider(apiKeyStore: store, configuration: configuration)
    },
    timeout: Duration = RefinementRouter.defaultTimeout,
    date: @escaping @Sendable () -> Date = { Date() },
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision =
      CloudRefinement.ownAppSensitivity(),
    usage: (any UsageEventRecording)? = nil
  ) {
    self.settingsStore = settingsStore
    self.apiKeyStore = apiKeyStore
    self.budgetSource = budgetSource
    self.makeProvider = makeProvider
    self.timeout = timeout > .zero ? timeout : RefinementRouter.defaultTimeout
    self.date = date
    self.sensitivity = sensitivity
    self.usage = usage
  }

  /// `original` を `instruction` に従って書き換える。
  ///
  /// - Throws: 呼び出し元の Task がキャンセルされた場合。キャンセルされたセッションの結果は使わない
  public func revise(
    _ original: String, instruction: String
  ) async throws(CancellationError) -> CloudRevisionOutcome {
    let settings = settingsStore.load()
    guard let configuration = try? ClaudeProvider.Configuration(model: settings.refinementModel)
    else {
      return .failed(.configurationUnavailable)
    }
    let provider = makeProvider(configuration, apiKeyStore)
    let transmission: OwnUtteranceRevisionTransmission
    do {
      transmission = try OwnUtteranceRevisionTransmission(
        text: original, to: provider.destination, consent: settings.consentState)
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
    guard let router = try? EditRouter(provider: provider, timeout: timeout) else {
      return .failed(.configurationUnavailable)
    }

    // 見込みの入力トークン数は、送る文章と指示から推定する
    let estimate = RefinementRequest(text: original + "\n" + instruction, mode: .natural)
    // 予算の確保は整形と同じ手順にする（確かめている間の月次予算・単価表の変更を反映する, AI-04）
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
    let outcome: EditOutcome
    let sent = CloudSendCapture()
    // 統計の推定費用の単価表（AI-08）。予算があれば予算の台帳に記録する額と同じ単価表（更新日もそろえる）、
    // 予算がなければ送る直前の設定の単価表で計算する
    let priceTable: PriceTable?
    if let budget {
      priceTable = await budget.budget.guard.estimator.priceTable
    } else {
      priceTable = UsageStoreBudgetSource.priceTable(from: latest.priceTable)
    }
    do throws(CancellationError) {
      outcome = try await router.edit(
        EditRequest(transmission, instruction: instruction), consent: consent,
        budget: budget?.budget, sensitivity: sensitivity, didSend: { sent.capture($0) })
    } catch {
      // 送信後にキャンセルされても課金されている可能性があるため、推定費用は記録する
      await budget?.finish()
      recordUsage(
        nil, report: sent.report, model: configuration.model, priceTable: priceTable)
      throw error
    }
    await budget?.finish()
    recordUsage(
      outcome, report: sent.report, model: configuration.model, priceTable: priceTable)

    switch outcome.content {
    case .proposal(let text): return .revised(text)
    case .notEdited(let reason): return .failed(RefinementNotice(editFailure: reason))
    }
  }
}

extension CloudRevision {
  /// 送ろうとした書き換えを統計に記録する（AI-08）。`outcome` が `nil` なら呼び出し元がキャンセルした。
  /// 送った後ならキャンセルとして記録し、送る前・送らずに終えた（同意の撤回・機密入力）なら記録しない
  private func recordUsage(
    _ outcome: EditOutcome?, report: CloudSendReport?, model: String, priceTable: PriceTable?
  ) {
    guard let usage else { return }
    let result: UsageEvent.Outcome
    switch outcome?.content {
    case nil:
      guard report != nil else { return }
      result = .cancelled
    case .proposal?:
      result = .succeeded
    case .notEdited(let reason)?:
      guard let failure = UsageEvent.Failure(reason) else { return }
      result = .failed(failure)
    }
    usage.record(
      .cloudSend(
        purpose: .edit, destination: .claude, model: model, at: date(), report: report,
        outcome: result, priceTable: priceTable))
  }
}

/// 声で直した結果。本文は書き換えた文章だけを持つ。
public enum CloudRevisionOutcome: Hashable, Sendable {
  /// 書き換えた文章
  case revised(String)
  /// 書き換えられなかった理由
  case failed(RefinementNotice)
}

// 書き換えた文章をログに出さないよう、文字列表現とリフレクションには種類と文字数だけを出す。
extension CloudRevisionOutcome: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .revised(let text): "CloudRevisionOutcome.revised(length: \(text.count))"
    case .failed(let notice): "CloudRevisionOutcome.failed(\(notice))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}
