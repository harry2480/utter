import Foundation
import Synchronization
import UtterCore

/// クラウドへ1回送った結果の数（AI-08）。本文・音声・API キーは持たない。
///
/// `RefinementRouter`・`EditRouter`・`OpenAISpeechRecognizer` が、送信の応答（または失敗）を受けて予算の予約を確定した直後に渡す。
/// 呼び出し元がキャンセルして結果が返らない場合も渡すため、統計の記録はこれを使う。予算の判定には使わない
public struct CloudSendReport: Hashable, Sendable {
  /// 応答にあったトークン使用量。失敗した・応答に含まれなかった場合は `nil`
  public let usage: TokenUsage?
  /// 送信の失敗。応答を受け取れたら `nil`（応答の検証の結果はここに含まない）
  public let failure: AIProviderError?
  /// 予算の台帳に記録した推定費用（AI-05）。予算を使わない・取り消した場合は `nil`
  public let recordedCost: RecordedEstimatedCost?
  /// 送った音声の長さ（クラウド STT のみ）
  public let audioDuration: Duration?
  /// 報告した時点で呼び出し元の Task が取り消されていたか。送信部が `.cancelled` を返しても、
  /// 呼び出し元が取り消していなければ利用者の取消ではない（送信部のキャンセル）
  public let isCallerCancelled: Bool

  public init(
    usage: TokenUsage?, failure: AIProviderError?, recordedCost: RecordedEstimatedCost?,
    audioDuration: Duration? = nil, isCallerCancelled: Bool = false
  ) {
    self.usage = usage
    self.failure = failure
    self.recordedCost = recordedCost
    self.audioDuration = audioDuration
    self.isCallerCancelled = isCallerCancelled
  }
}

/// `CloudSendReport` を受け取って持っておく入れ物。
///
/// ルーターへ `didSend: capture.capture` として渡し、結果が返った後（キャンセルで返らなかった場合も）に `report` を読む。
/// 送らなければ `report` は `nil` のまま
public final class CloudSendCapture: Sendable {
  private let state = Mutex<CloudSendReport?>(nil)

  public init() {}

  /// 最後に受け取った報告
  public var report: CloudSendReport? {
    state.withLock { $0 }
  }

  public func capture(_ report: CloudSendReport) {
    state.withLock { $0 = report }
  }
}

extension UsageEvent.Failure {
  /// 送信の失敗（AI-06）を統計の区分にする。呼び出し元のキャンセルは結果の区分（`cancelled`）で表すため、
  /// ここでの `.cancelled` は送信部のキャンセルとして扱う
  public init(_ error: AIProviderError) {
    switch error {
    case .timeout: self = .timeout
    case .authenticationExpired: self = .authenticationExpired
    case .quotaExceeded: self = .quotaExceeded
    case .budgetExceeded: self = .budgetExceeded
    case .budgetUnverifiable: self = .budgetUnverifiable
    case .networkUnavailable: self = .networkUnavailable
    case .invalidResponse: self = .invalidResponse
    case .cancelled: self = .providerCancelled
    }
  }

  /// 整形の退避の理由を統計の区分にする。送らずに退避した理由（同意・機密入力）は `nil`
  public init?(_ reason: RefinementFallbackReason) {
    switch reason {
    case .consentNotGranted, .sensitiveInputSuppressed: return nil
    case .providerFailed(let error): self.init(error)
    case .validationFailed: self = .validationFailed
    }
  }

  /// 編集できなかった理由を統計の区分にする。送らなかった理由（空の指示・同意・機密入力など）は `nil`
  public init?(_ reason: EditFailureReason) {
    switch reason {
    case .emptyInstruction, .consentNotGranted, .destinationMismatch, .sensitiveInputSuppressed:
      return nil
    case .providerFailed(let error): self.init(error)
    case .validationFailed: self = .validationFailed
    }
  }
}

extension UsageEvent {
  /// クラウドへの送信の1件を作る（AI-08）。
  ///
  /// 推定費用は、予算の台帳に記録した額（`report.recordedCost`）があればそれを、なければ `priceTable` と応答のトークン数から
  /// `CostEstimator` で計算する（記録した時点の単価表。後で単価表を変えても計算し直さない）。単価表がない・単価表にモデルがない・
  /// 応答にトークン数がない場合は推定費用なし。トークン課金ではない送信先（Sign in with ChatGPT）には `priceTable` を渡さない。
  ///
  /// - Parameters:
  ///   - report: 送った結果。予算超過などで送らなかった場合は `nil`（トークン数・推定費用なし）
  ///   - priceTable: 記録する時点の単価表。更新日も残す
  public static func cloudSend(
    purpose: Purpose, destination: Destination, model: String, at date: Date,
    report: CloudSendReport?, outcome: Outcome, priceTable: PriceTable?
  ) -> UsageEvent {
    let usage = report?.usage
    var cost: EstimatedCost?
    if let priceTable, let updatedOn = UsageDate(priceTable.updatedOn) {
      if let recorded = report?.recordedCost {
        cost = EstimatedCost(
          amount: recorded.cost.amount, currencyCode: recorded.cost.currency.code,
          priceTableUpdatedOn: updatedOn)
      } else if let usage,
        let estimated = try? CostEstimator(priceTable: priceTable).estimate(
          model: model, usage: usage)
      {
        cost = EstimatedCost(
          amount: estimated.amount, currencyCode: estimated.currency.code,
          priceTableUpdatedOn: updatedOn)
      }
    }
    return UsageEvent(
      occurredAt: date, purpose: purpose, destination: destination, model: model,
      inputTokens: usage?.inputTokens, outputTokens: usage?.outputTokens,
      audioSeconds: report?.audioDuration.map(Self.seconds), estimatedCost: cost,
      outcome: outcome)
  }

  /// 送信の失敗だけから決める結果の区分。応答を受け取れたら成功。`cancelled` は呼び出し元が取り消したときだけで、
  /// 呼び出し元が取り消していない送信部のキャンセルは失敗（`providerCancelled`）にする
  public static func sendOutcome(_ report: CloudSendReport) -> Outcome {
    switch report.failure {
    case nil: .succeeded
    case .cancelled? where report.isCallerCancelled: .cancelled
    case let failure?: .failed(Failure(failure))
    }
  }

  /// 秒（小数を含む）
  public static func seconds(_ duration: Duration) -> Double {
    let (seconds, attoseconds) = duration.components
    return Double(seconds) + Double(attoseconds) / 1e18
  }
}

extension UsageDate {
  /// 単価表の更新日
  public init?(_ date: CivilDate) {
    self.init(year: date.year, month: date.month, day: date.day)
  }
}
