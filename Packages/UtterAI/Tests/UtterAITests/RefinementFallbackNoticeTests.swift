import Testing
import UtterCore

@testable import UtterAI

/// 退避した理由から HUD の通知の種類を導く（4.1節, AC-16, AI-06）。
///
/// 通知の種類は関連値を持たない区分だけのため、発話本文・キー・トークンを含められない。
struct RefinementFallbackNoticeTests {
  private static let reasons: [RefinementFallbackReason] =
    [.consentNotGranted, .sensitiveInputSuppressed]
    + AIProviderError.allCases.map(RefinementFallbackReason.providerFailed)
    + RefinementValidationFailure.allCases.map(RefinementFallbackReason.validationFailed)

  @Test("AC-16, AI-06: 退避の理由ごとに対応する通知の種類になる")
  func mapsEachReason() {
    #expect(RefinementFallbackNotice(reason: .consentNotGranted) == .consentNotGranted)
    #expect(RefinementFallbackNotice(reason: .sensitiveInputSuppressed) == .sensitiveInput)
    #expect(RefinementFallbackNotice(reason: .providerFailed(.timeout)) == .timeout)
    #expect(
      RefinementFallbackNotice(reason: .providerFailed(.authenticationExpired))
        == .authenticationExpired)
    #expect(RefinementFallbackNotice(reason: .providerFailed(.quotaExceeded)) == .quotaExceeded)
    #expect(RefinementFallbackNotice(reason: .providerFailed(.budgetExceeded)) == .budgetExceeded)
    #expect(
      RefinementFallbackNotice(reason: .providerFailed(.networkUnavailable)) == .networkUnavailable)
    #expect(
      RefinementFallbackNotice(reason: .providerFailed(.invalidResponse)) == .invalidResponse)
    #expect(RefinementFallbackNotice(reason: .providerFailed(.cancelled)) == .providerCancelled)
    for failure in RefinementValidationFailure.allCases {
      #expect(RefinementFallbackNotice(reason: .validationFailed(failure)) == .validationFailed)
    }
  }

  @Test("AC-16: すべての通知の種類に、いずれかの退避の理由が対応する")
  func everyNoticeIsReachable() {
    let notices = Set(Self.reasons.map(RefinementFallbackNotice.init(reason:)))
    #expect(notices == Set(RefinementFallbackNotice.allCases))
  }

  @Test("AC-16: クラウド整形の結果と Raw モードでは退避の通知を出さない")
  func noNoticeWithoutFallback() {
    #expect(RefinementOutcome(text: "本文", source: .cloud).fallbackNotice == nil)
    #expect(RefinementOutcome(text: "本文", source: .raw).fallbackNotice == nil)
    #expect(
      RefinementOutcome(text: "本文", source: .localFallback(.providerFailed(.timeout)))
        .fallbackNotice == .timeout)
  }
}
