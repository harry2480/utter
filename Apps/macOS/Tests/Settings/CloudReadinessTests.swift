import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

/// 設定画面に出す「足りないもの」（AC-06, AC-12, AI-04, AI-05）
struct CloudReadinessTests {
  private func readiness(
    claudeKey: APIKeySettingsModel.Status? = .saved,
    openAIKey: APIKeySettingsModel.Status? = .saved,
    chatGPT: ChatGPTAccountSession.Status? = .signedOut(hasRegistration: false),
    granting transmissions: [CloudTransmission] = [], settings: AppSettings = AppSettings()
  ) -> CloudReadiness {
    var consent = ConsentState()
    for transmission in transmissions { consent.grant(.transmission(transmission)) }
    return CloudReadiness(
      claudeKey: claudeKey, openAIKey: openAIKey, chatGPT: chatGPT, consent: consent,
      form: SettingsForm(settings: settings))
  }

  @Test("AC-06, AC-12: Claude を使うものは、キーと使いみちごとの許可が要る。別の使いみちの許可では足りない")
  func claudeNeedsKeyAndPermissionForEachUse() {
    let none = readiness(claudeKey: .notSaved)
    #expect(none.missing(for: .refinement(.claude)) == ["Claude の API キー", "送信の許可"])

    let refinementOnly = readiness(granting: [.textRefinement(.claude)])
    #expect(refinementOnly.missing(for: .refinement(.claude)) == [])
    for use in [CloudUse.editSelection, .translation, .ask] {
      #expect(refinementOnly.missing(for: use) == ["送信の許可"])
    }
  }

  @Test("AC-12: キーやサインインの状態を確かめるまでは、足りないとも足りるとも示さない")
  func unknownStatusShowsNothing() {
    let unknown = readiness(claudeKey: nil, openAIKey: nil, chatGPT: nil)
    for use in [
      CloudUse.refinement(.claude), .refinement(.chatGPTSignIn), .refinement(.openAIAPIKey),
      .speechRecognition,
    ] {
      #expect(unknown.missing(for: use) == nil)
    }
    #expect(unknown.missing(for: .refinement(.localBasic)) == [])
  }

  @Test("AI-04, AI-05: 月の上限は任意で、入れたときだけ使うモデルの単価が要る")
  func priceIsNeededOnlyWithLimit() throws {
    #expect(readiness(granting: [.ask(.claude)]).missing(for: .ask) == [])

    var settings = AppSettings(refinementModel: "model-a")
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 500, currencyCode: "JPY")
    let granted: [CloudTransmission] = [.ask(.claude), .speechRecognition]
    #expect(
      readiness(granting: granted, settings: settings).missing(for: .ask) == ["model-a の単価と更新日"])

    settings.priceTable = PriceTableSetting(
      currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 12, day: 1),
      prices: [
        try #require(
          ModelPriceSetting(
            model: "model-a", inputPerMillionTokens: 1, outputPerMillionTokens: 2))
      ])
    let priced = readiness(granting: granted, settings: settings)
    #expect(priced.missing(for: .ask) == [])
    #expect(priced.missing(for: .speechRecognition)?.count == 1)
  }

  @Test("AI-01, #50: ChatGPT プランは、サインイン・プランの利用の許可・モデル・送信の許可が要る")
  func chatGPTSignInNeeds() {
    #expect(
      readiness().missing(for: .refinement(.chatGPTSignIn))
        == ["ChatGPT へのサインイン", "モデル", "送信の許可"])
    #expect(
      readiness(
        chatGPT: .signedIn(email: nil, planUsage: .notGranted),
        granting: [.textRefinement(.chatGPT)]
      ).missing(for: .refinement(.chatGPTSignIn)) == ["ChatGPT プランの利用の許可", "モデル"])
  }

  @Test("AI-01, #58: OpenAI の API キー方式は、キー・モデル名・送信の許可が要る")
  func openAIAPIKeyNeeds() {
    #expect(
      readiness(openAIKey: .notSaved).missing(for: .refinement(.openAIAPIKey))
        == ["OpenAI の API キー", "モデル名", "送信の許可"])
  }
}
