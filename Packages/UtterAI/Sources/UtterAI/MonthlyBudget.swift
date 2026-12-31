import Foundation

/// 月ごとの予算上限（AI-04, AI-05）。上限は利用者が設定する値で、推定費用と同じ通貨で比べる。
public struct MonthlyBudget: Hashable, Sendable {
  /// 上限。上限なし（`isUnlimited`）のときは 0 で、比べない
  public let limitAmount: Decimal
  public let currency: CostCurrency
  /// 上限なし（月次予算が未設定, AI-04）。上限を確かめずに許可し、推定できる費用だけを記録する
  public let isUnlimited: Bool

  public init(limitAmount: Decimal, currency: CostCurrency) throws(PricingError) {
    guard limitAmount >= 0 else {
      throw .negativeAmount
    }
    self.limitAmount = limitAmount
    self.currency = currency
    self.isUnlimited = false
  }

  private init(unlimitedIn currency: CostCurrency) {
    self.limitAmount = 0
    self.currency = currency
    self.isUnlimited = true
  }

  /// 上限なしの予算（AI-04: 月次予算が未設定なら上限なしで送る）。
  /// 費用を推定できない送信（単価表にないモデル）も許可し、その見込み費用は 0 として扱う（記録しない）
  public static func unlimited(currency: CostCurrency) -> MonthlyBudget {
    MonthlyBudget(unlimitedIn: currency)
  }

  /// 送信前に、今月の累計と今回の送信の見込み費用が上限に収まるかを判定する。
  ///
  /// 費用を推定できない送信（単価表にないモデル、通貨の不一致）は予算を守れないため、許可しない。
  /// 判定と記録は別の呼び出しなので、並行して送信すると上限をその件数分超えうる。
  /// 並行送信がありうる場合は、予約と記録をまとめて行う `BudgetGuard` を使う。
  ///
  /// - Parameter expectedUsage: 今回の送信の見込みのトークン使用量（入力の見込みと出力の上限など）
  public func check(
    model: String,
    expectedUsage: TokenUsage,
    estimator: CostEstimator,
    ledger: MonthlyUsageLedger,
    in month: YearMonth
  ) -> BudgetDecision {
    decide(
      model: model, expectedUsage: expectedUsage, estimator: estimator, ledger: ledger, in: month,
      reserved: 0
    ).decision
  }

  /// `reserved` は送信中でまだ記録されていない見込み費用の合計。許可した場合は今回の見込み費用も返す。
  /// 上限なしで単価がなく推定できない場合は、許可して見込み費用を `nil` にする。
  func decide(
    model: String,
    expectedUsage: TokenUsage,
    estimator: CostEstimator,
    ledger: MonthlyUsageLedger,
    in month: YearMonth,
    reserved: Decimal
  ) -> (decision: BudgetDecision, pending: EstimatedCost?) {
    guard ledger.currency == currency, estimator.priceTable.currency == currency else {
      return (.cannotEstimate(.currencyMismatch), nil)
    }
    let pending: EstimatedCost
    do throws(CostEstimationError) {
      pending = try estimator.estimate(model: model, usage: expectedUsage)
    } catch {
      guard isUnlimited else { return (.cannotEstimate(.estimationFailed(error)), nil) }
      return (.allowed, nil)
    }
    guard !isUnlimited else { return (.allowed, pending) }
    let spent = ledger.spent(in: month) + reserved
    guard spent < limitAmount, spent + pending.amount <= limitAmount else {
      return (.exceeded, nil)
    }
    return (.allowed, pending)
  }

  /// `check` が許可しなければ、上限を超えるなら `budgetExceeded` を、推定できないなら `budgetUnverifiable` を投げる。
  public func ensureCanSend(
    model: String,
    expectedUsage: TokenUsage,
    estimator: CostEstimator,
    ledger: MonthlyUsageLedger,
    in month: YearMonth
  ) throws(AIProviderError) {
    let decision = check(
      model: model, expectedUsage: expectedUsage, estimator: estimator, ledger: ledger, in: month)
    guard decision == .allowed else {
      throw decision.providerError
    }
  }
}

/// 送信前の予算判定の結果（AI-04, AI-05）。
public enum BudgetDecision: Hashable, Sendable {
  case allowed
  /// 今月の累計、または累計と今回の見込み費用の合計が上限を超える
  case exceeded
  /// 費用を推定できないため予算を守れない
  case cannotEstimate(Reason)

  /// 送らなかった理由のエラー。許可した結果では使わない
  var providerError: AIProviderError {
    switch self {
    case .allowed, .exceeded: .budgetExceeded
    case .cannotEstimate: .budgetUnverifiable
    }
  }

  public enum Reason: Hashable, Sendable {
    /// 予算・台帳・単価表の通貨が一致しない
    case currencyMismatch
    case estimationFailed(CostEstimationError)
  }
}
