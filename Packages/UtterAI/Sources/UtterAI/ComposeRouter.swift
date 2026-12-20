import UtterCore

/// Compose（iOS-11）の指示をクラウド AI へ1回だけ送り、応答を検証して下書きを返す。
///
/// 送信には送信先への Compose の同意（`CloudTransmission.compose`）が要り、整形の同意では送らない（AC-06）。
/// 同意・機密入力の確認と予算の予約は `EditRouter` と同じ二段で行う（予約の前と、予約を待った後の送る直前）。
/// 予約を待つ間に同意を撤回した・機密入力へ変わったら、送らずに予約を取り消す。
/// 失敗しても再送や別のクラウド AI への切り替えはせず、ローカルで文章を作らない（AI-04）
public struct ComposeRouter: Sendable {
  /// 応答待ちの上限時間の既定値。実機で見直す（#276 の仮置き）
  public static let defaultTimeout: Duration = .seconds(15)

  public let provider: any AIComposeProvider
  public let validator: ComposeValidator
  public let timeout: Duration

  public init(
    provider: any AIComposeProvider,
    validator: ComposeValidator = ComposeValidator(),
    timeout: Duration = ComposeRouter.defaultTimeout
  ) throws(RefinementRouterError) {
    guard timeout > .zero else { throw .nonPositiveTimeout }
    self.provider = provider
    self.validator = validator
    self.timeout = timeout
  }

  /// 指示に従って文章を作る。
  ///
  /// - Parameters:
  ///   - consent: 最新の同意状態を返す。予約の前と、予約を待った後の送る直前に呼ぶ。同期的に呼ぶため、メインスレッドを待たずに返す
  ///   - budget: 予算上限の設定（AI-04, AI-05）。扱いは `RefinementRouter.refine` と同じで、推定費用は整形と同じ今月の累計に入る
  ///   - sensitivity: その時点の入力先の判定。`allowsCloudTransmission` でなければ送らない。確認を省略できないよう既定値は持たせない
  ///   - didSend: 送って予約を確定した直後に1回だけ呼ぶ（統計の記録, AI-08）。送らなかったときは呼ばない
  /// - Throws: 呼び出し元の Task がキャンセルされた場合
  public func compose(
    _ request: ComposeRequest,
    consent: @Sendable () -> ConsentState,
    budget: RefinementBudget?,
    sensitivity: @Sendable () -> SensitiveInputDecision,
    didSend: @Sendable (CloudSendReport) -> Void = { _ in }
  ) async throws(CancellationError) -> ComposeOutcome {
    if Task.isCancelled { throw CancellationError() }
    if request.instruction.allSatisfy(\.isWhitespace) {
      return ComposeOutcome(content: .notComposed(.emptyInstruction))
    }
    guard request.destination == provider.destination else {
      return ComposeOutcome(content: .notComposed(.destinationMismatch))
    }
    guard consent().allows(request.requiredConsent) else {
      return ComposeOutcome(content: .notComposed(.consentNotGranted))
    }
    guard sensitivity().allowsCloudTransmission else {
      return ComposeOutcome(content: .notComposed(.sensitiveInputSuppressed))
    }

    let reservation: BudgetReservation?
    switch try await RefinementRouter.reserve(budget) {
    case .success(let reserved):
      reservation = reserved
    case .failure(let error):
      return ComposeOutcome(content: .notComposed(.providerFailed(error)))
    }
    // 送る直前に同意と入力先を確かめ直す。予算を使わないときも確かめる
    var reason: ComposeFailureReason?
    if !consent().allows(request.requiredConsent) {
      reason = .consentNotGranted
    } else if !sensitivity().allowsCloudTransmission {
      reason = .sensitiveInputSuppressed
    }
    if let reason {
      if let budget, let reservation {
        await budget.guard.cancel(reservation)
      }
      if Task.isCancelled { throw CancellationError() }
      return ComposeOutcome(content: .notComposed(reason))
    }

    let provider = provider
    let started = ContinuousClock.now
    let result = await RefinementRouter.requestWithTimeout(timeout) {
      () async -> RefinementResult in
      do throws(AIProviderError) {
        return .success(try await provider.compose(request))
      } catch {
        return .failure(error)
      }
    }
    AILog.requestFinished(.compose(provider.destination), result: result, elapsed: .now - started)
    var recordedCost: RecordedEstimatedCost?
    if let budget, let reservation {
      recordedCost = await budget.guard.resolve(reservation, with: result.map(\.usage))
    }
    didSend(
      CloudSendReport(
        usage: try? result.get().usage, failure: RefinementRouter.failure(of: result),
        recordedCost: recordedCost, isCallerCancelled: Task.isCancelled))
    if Task.isCancelled { throw CancellationError() }

    switch result {
    case .success(let response):
      if let failure = validator.validate(response.text, for: request) {
        AILog.response.notice(
          "Compose の応答を使えませんでした: 理由=\(AILog.label(failure), privacy: .public) 全体=\(response.text.count, privacy: .public)文字"
        )
        return ComposeOutcome(
          content: .notComposed(.validationFailed(failure)), usage: response.usage)
      }
      return ComposeOutcome(
        content: .draft(EditRouter.trimmingNewlines(response.text)), usage: response.usage)
    case .failure(let error):
      return ComposeOutcome(content: .notComposed(.providerFailed(error)))
    }
  }
}

extension UsageEvent.Failure {
  /// Compose で作れなかった理由を統計の区分にする。送らなかった理由（空の指示・同意・機密入力など）は `nil`
  public init?(_ reason: ComposeFailureReason) {
    switch reason {
    case .emptyInstruction, .consentNotGranted, .destinationMismatch, .sensitiveInputSuppressed:
      return nil
    case .providerFailed(let error): self.init(error)
    case .validationFailed: self = .validationFailed
    }
  }
}
