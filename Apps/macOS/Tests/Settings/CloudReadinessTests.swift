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
      settings: settings)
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

  @Test("AI-04, AI-05: 月の上限は任意で、入れたときだけ使うモデルの単価と為替レートが要る")
  func priceIsNeededOnlyWithLimit() throws {
    #expect(readiness(granting: [.ask(.claude)]).missing(for: .ask) == [])

    var settings = AppSettings(refinementModel: "model-a")
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 500, currencyCode: "JPY")
    let granted: [CloudTransmission] = [.ask(.claude), .speechRecognition]
    #expect(
      readiness(granting: granted, settings: settings).missing(for: .ask)
        == ["model-a の単価と更新日", "為替レートの取得"])

    settings.priceTable = PriceTableSetting(
      currencyCode: "USD", updatedOn: CalendarDay(year: 2026, month: 12, day: 1),
      prices: [
        try #require(
          ModelPriceSetting(
            model: "model-a", inputPerMillionTokens: 1, outputPerMillionTokens: 2))
      ])
    #expect(readiness(granting: granted, settings: settings).missing(for: .ask) == ["為替レートの取得"])

    settings.yenPerDollar = 150
    let priced = readiness(granting: granted, settings: settings)
    #expect(priced.missing(for: .ask) == [])
    #expect(priced.missing(for: .speechRecognition)?.count == 1)
  }

  @Test("AI-05: 金額が空の単価の行は保存されないため、足りないものに数える")
  func incompletePriceRowIsMissing() {
    var settings = AppSettings(refinementModel: "model-a")
    settings.yenPerDollar = 150
    var form = SettingsForm(settings: settings)
    form.budgetLimit = "500"
    form.priceUpdatedOn = CalendarDay(year: 2026, month: 12, day: 1)
    form.addPriceRow()
    form.priceRows[0].model = "model-a"
    let incomplete = readiness(
      granting: [.ask(.claude)], settings: form.applying(to: settings).settings)
    #expect(incomplete.missing(for: .ask) == ["model-a の単価と更新日"])
  }

  @Test("TRN-16: 翻訳で高精度を選ぶと、高精度のモデルの単価を見る")
  func accurateTranslationUsesItsOwnPrice() {
    var settings = AppSettings(refinementModel: "model-a")
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 5, currencyCode: "USD")
    settings.translationPreferences.modelTier = .accurate
    settings.translationPreferences.accurateModel = "model-b"
    #expect(
      readiness(granting: [.translation(.claude)], settings: settings).missing(for: .translation)
        == ["model-b の単価と更新日"])
  }

  @Test("AI-01, #50: ChatGPT の利用上限での停止と、プランを使えないアカウントは、許可の不足と分けて示す")
  func chatGPTPlanProblemsAreDistinct() {
    func missing(_ usage: ChatGPTAccountSession.PlanUsage) -> [String]? {
      readiness(
        chatGPT: .signedIn(email: nil, planUsage: usage), granting: [.textRefinement(.chatGPT)],
        settings: AppSettings(chatGPTRefinementModel: "model-c")
      ).missing(for: .refinement(.chatGPTSignIn))
    }
    #expect(missing(.enabled) == [])
    #expect(missing(.pausedForUsageLimit) == ["ChatGPT への送信の再開（利用上限で停止中）"])
    #expect(missing(.notEligible) == ["ChatGPT プランを使えるアカウント"])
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
