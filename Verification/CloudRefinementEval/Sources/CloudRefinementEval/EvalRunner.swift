import Foundation
import Synchronization
import UtterAI
import UtterCore
import UtterEvaluation

/// 計画の発話を1件ずつ、アプリと同じ `RefinementRouter` で整形する。
///
/// ルーターが指示文の組み立て（プロバイダーの `RefinementPromptBuilder`）・応答の検証（`RefinementValidator`）・
/// 仕上げ（紛れのないフィラーの除去・前後の空白の除去）を行う。送るのは同意の確認と予算の予約を通ったときだけで、
/// 失敗しても同じ発話を再送しない（AI-04）。退避したローカル整形の結果は評価に使わない。
public struct EvalRunner: Sendable {
  /// 送ったが失敗した（上限時間の超過・通信失敗・応答を解釈できないなど）件がこれだけ続いたら、残りを送らない。
  /// これらの失敗は課金されている可能性があるため、続けて送り続けない
  public static let maxConsecutiveFailures = 3

  /// この道具が機密入力の判定に渡すアプリの識別子（機密アプリ・除外アプリには当たらない）
  static let appIdentifier = "utter.verification.cloud-refinement-eval"

  let router: RefinementRouter
  let budgetGuard: BudgetGuard
  let model: String
  let month: YearMonth
  let consent: ConsentState

  /// - Parameters:
  ///   - provider: 本番は `ClaudeProvider`。テストは Stub
  ///   - budgetGuard: 費用の上限（`--max-cost`）を月次予算として持つ。送る前に見込み費用を予約し、超えるなら送らない
  public init(
    provider: any AIProvider, budgetGuard: BudgetGuard, model: String, month: YearMonth,
    timeout: Duration
  ) throws(RefinementRouterError) {
    router = try RefinementRouter(provider: provider, timeout: timeout)
    self.budgetGuard = budgetGuard
    self.model = model
    self.month = month
    // `--yes` を、この道具での Claude への整形の送信の同意とする（AC-06）
    var consent = ConsentState()
    consent.grant(.transmission(.textRefinement(provider.destination)))
    self.consent = consent
  }

  /// 計画を順に整形する。認証の失敗・利用枠の不足・費用の上限に達したら、残りは送らない。
  ///
  /// - Parameter progress: 1件終わるたびに、番号（1始まり）と結果を渡す。本文は渡さない
  public func run(
    _ plan: EvalPlan, progress: @Sendable (Int, EvalRecord) -> Void = { _, _ in }
  ) async -> [EvalRecord] {
    let consent = self.consent
    let sensitivity = SensitiveInputPolicy().decide(
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: Self.appIdentifier))
    var records: [EvalRecord] = []
    var stopped = false
    // 送ったが失敗した（プロバイダーの失敗）件が続いた数。応答を受け取れた発話で 0 に戻す
    var consecutiveFailures = 0
    for (offset, item) in plan.items.enumerated() {
      let record: EvalRecord
      if let skip = item.skipReason {
        record = EvalRecord(sample: item.sample, status: .notSent(skip))
      } else if stopped {
        record = EvalRecord(sample: item.sample, status: .notSent(.stoppedAfterFailure))
      } else if let request = item.request, let expectedUsage = item.expectedUsage {
        let budget = RefinementBudget(
          guard: budgetGuard, model: model, expectedUsage: expectedUsage, month: month)
        // 送った後に中断されたときも、台帳に記録した費用を結果に残すため、送信の報告を受け取っておく
        let sent = SendReportBox()
        do throws(CancellationError) {
          let outcome = try await router.refine(
            request, consent: { consent }, budget: budget, sensitivity: { sensitivity },
            didSend: { report in sent.report.withLock { $0 = report } })
          record = EvalRecord(sample: item.sample, outcome: outcome)
        } catch {
          if let report = sent.report.withLock({ $0 }) {
            // 送った後の中断：課金されている可能性があるため、送って失敗した件として費用ごと残す
            record = EvalRecord(
              sample: item.sample, status: .providerFailed(.cancelled), usage: report.usage,
              recordedCost: report.recordedCost?.cost)
          } else {
            record = EvalRecord(sample: item.sample, status: .notSent(.cancelled))
          }
        }
        if case .providerFailed = record.status {
          consecutiveFailures += 1
        } else {
          consecutiveFailures = 0
        }
        stopped =
          record.status.stopsRemaining
          || consecutiveFailures >= Self.maxConsecutiveFailures
      } else {
        record = EvalRecord(sample: item.sample, status: .notSent(.noSTTOutput))
      }
      records.append(record)
      progress(offset + 1, record)
    }
    return records
  }
}

/// 1発話の結果
public struct EvalRecord: Hashable, Sendable {
  /// 整形が検証を通ったときだけ `refinedOutput` を持つ
  public let sample: EvaluationSample
  public let status: EvalStatus
  public let usage: TokenUsage?
  /// 予算の台帳に記録した推定費用（課金されている可能性がある失敗を含む）
  public let recordedCost: EstimatedCost?

  init(
    sample: EvaluationSample, status: EvalStatus, usage: TokenUsage? = nil,
    recordedCost: EstimatedCost? = nil
  ) {
    self.sample = sample.replacingRefinement(with: nil)
    self.status = status
    self.usage = usage
    self.recordedCost = recordedCost
  }

  init(sample: EvaluationSample, outcome: RefinementOutcome) {
    switch outcome.source {
    case .cloud:
      status = .refined
      self.sample = sample.replacingRefinement(with: outcome.text)
    case .raw:
      status = .notSent(.rawMode)
      self.sample = sample.replacingRefinement(with: nil)
    case .localFallback(let reason):
      status = EvalStatus(reason)
      // 退避したローカル整形の結果は、クラウド整形の評価に混ぜない
      self.sample = sample.replacingRefinement(with: nil)
    }
    usage = outcome.usage
    recordedCost = outcome.recordedCost?.cost
  }
}

/// 1発話の整形の結果の区分。本文は持たない
public enum EvalStatus: Hashable, Sendable {
  /// 応答が検証を通り、仕上げた結果を `refinedOutput` に書いた
  case refined
  /// 応答が検証で弾かれた
  case validationFailed(RefinementValidationFailure)
  /// 送ったが失敗した（通信失敗・上限時間の超過・認証の失敗など）
  case providerFailed(AIProviderError)
  /// 送らなかった
  case notSent(NotSentReason)

  init(_ reason: RefinementFallbackReason) {
    switch reason {
    case .validationFailed(let failure): self = .validationFailed(failure)
    case .providerFailed(.budgetExceeded): self = .notSent(.budgetExceeded)
    case .providerFailed(.budgetUnverifiable): self = .notSent(.budgetUnverifiable)
    case .providerFailed(let error): self = .providerFailed(error)
    case .consentNotGranted: self = .notSent(.consentNotGranted)
    case .sensitiveInputSuppressed: self = .notSent(.sensitiveInputSuppressed)
    }
  }

  /// 残りの発話を送っても同じく失敗する（課金だけが増えうる）ため、止めるか
  var stopsRemaining: Bool {
    switch self {
    case .providerFailed(.authenticationExpired), .providerFailed(.quotaExceeded),
      .providerFailed(.cancelled), .notSent(.budgetExceeded), .notSent(.budgetUnverifiable),
      .notSent(.cancelled):
      true
    default:
      false
    }
  }

  /// JSON と集計に書く区分名
  public var name: String {
    switch self {
    case .refined: "refined"
    case .validationFailed: "validationFailed"
    case .providerFailed: "providerFailed"
    case .notSent: "notSent"
    }
  }

  /// JSON と集計に書く理由。`refined` は `nil`
  public var reason: String? {
    switch self {
    case .refined: nil
    case .validationFailed(let failure): "\(failure)"
    case .providerFailed(let error): "\(error)"
    case .notSent(let reason): reason.rawValue
    }
  }
}

/// 送らなかった理由
public enum NotSentReason: String, Hashable, Sendable {
  /// 費用の上限（`--max-cost`）に達する
  case budgetExceeded
  /// 費用を推定できず、上限に収まるかを確かめられない（単価表にないモデルなど）。計画の時点で弾くため通常は起きない
  case budgetUnverifiable
  /// `--text stt-output` で、発話に `sttOutput` がない
  case noSTTOutput
  /// 前の発話で認証の失敗・利用枠の不足・費用の上限に達したか、送ったが失敗した件が続いたため止めた
  case stoppedAfterFailure
  /// 中断された
  case cancelled
  /// 以下はこの道具では起きない（同意は `--yes` で付与し、機密入力に当たらず、Raw を受け付けない）
  case consentNotGranted
  case sensitiveInputSuppressed
  case rawMode
}

/// `RefinementRouter.refine` の送信の報告を、中断の例外の後でも読めるよう預かる
private final class SendReportBox: Sendable {
  let report = Mutex<CloudSendReport?>(nil)
}
