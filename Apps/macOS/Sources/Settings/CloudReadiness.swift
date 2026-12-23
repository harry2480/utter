import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// クラウドへ送る使いみち（AC-06, AI-01）
enum CloudUse: Hashable, Sendable {
  case refinement(RefinementProviderChoice)
  case speechRecognition
  case editSelection
  case translation
  case ask
}

/// 使いみちごとに、送るのに足りないものを数える（AC-06, AC-12, AI-04, AI-05）。
///
/// 設定画面の案内にだけ使う。送信の可否は、これまでどおり送る直前に各経路が確かめる
struct CloudReadiness {
  /// まだ確かめていなければ `nil`
  var claudeKey: APIKeySettingsModel.Status?
  var openAIKey: APIKeySettingsModel.Status?
  var chatGPT: ChatGPTAccountSession.Status?
  let consent: ConsentState
  /// 実際に使われる設定（`SettingsModel.effectiveSettings`）。問題のある入力は反映されていない
  let settings: AppSettings

  /// 足りないもの。空なら使える。キーやサインインの状態をまだ確かめていなければ `nil`
  func missing(for use: CloudUse) -> [String]? {
    switch use {
    case .refinement(.localBasic):
      return []
    case .refinement(.claude):
      return claude(.textRefinement(.claude), model: settings.refinementModel)
    case .editSelection:
      return claude(.editSelection(.claude), model: settings.refinementModel)
    case .translation:
      let model = settings.translationPreferences.resolvedModel(
        refinementModel: settings.refinementModel)
      return claude(.translation(.claude), model: model)
    case .ask:
      let model = settings.askPreferences.resolvedModel(refinementModel: settings.refinementModel)
      return claude(.ask(.claude), model: model)
    case .refinement(.chatGPTSignIn):
      return chatGPTSignIn
    case .refinement(.openAIAPIKey):
      guard let openAIKey else { return nil }
      let model = settings.openAIRefinementModel
      return key("OpenAI の API キー", openAIKey) + (model.isEmpty ? ["モデル名"] : [])
        + permission(.textRefinement(.chatGPT)) + (model.isEmpty ? [] : price(of: model))
    case .speechRecognition:
      guard let openAIKey else { return nil }
      return key("OpenAI の API キー", openAIKey) + permission(.speechRecognition)
        + price(of: CloudSpeechRecognitionPipeline.model)
    }
  }

  private func claude(_ transmission: CloudTransmission, model: String) -> [String]? {
    guard let claudeKey else { return nil }
    return key("Claude の API キー", claudeKey) + permission(transmission) + price(of: model)
  }

  private var chatGPTSignIn: [String]? {
    guard let chatGPT else { return nil }
    var missing: [String] = []
    switch chatGPT {
    case .signedIn(_, .enabled): break
    case .signedIn(_, .notGranted): missing.append("ChatGPT プランの利用の許可")
    case .signedIn(_, .pausedForUsageLimit): missing.append("ChatGPT への送信の再開（利用上限で停止中）")
    case .signedIn(_, .notEligible): missing.append("ChatGPT プランを使えるアカウント")
    case .signedOut: missing.append("ChatGPT へのサインイン")
    case .unavailable: missing.append("ChatGPT へのサインイン（Keychain を読めません）")
    }
    if settings.chatGPTRefinementModel.isEmpty { missing.append("モデル") }
    return missing + permission(.textRefinement(.chatGPT))
  }

  private func key(_ name: String, _ status: APIKeySettingsModel.Status) -> [String] {
    switch status {
    case .saved: []
    case .notSaved: [name]
    case .unavailable: ["\(name)（Keychain を読めません）"]
    }
  }

  private func permission(_ transmission: CloudTransmission) -> [String] {
    consent.allows(transmission) ? [] : ["送信の許可"]
  }

  /// 月の上限を決めているときだけ、そのモデルの単価と、円の上限をドルに直すレートが要る（AI-04, AI-05）
  private func price(of model: String) -> [String] {
    guard settings.monthlyBudget != nil else { return [] }
    let table = CloudCostBridge.priceTable(from: settings.priceTable)
    var missing = table?.price(for: model) == nil ? ["\(model) の単価と更新日"] : []
    guard let currency = table?.currency ?? (try? CostCurrency(code: CloudCostBridge.dollarCode))
    else { return missing }
    do throws(CloudCostBridge.Unavailable) {
      _ = try CloudCostBridge.budget(from: settings, priceCurrency: currency)
    } catch {
      missing.append(error == .exchangeRateUnavailable ? "為替レートの取得" : "円での月の上限")
    }
    return missing
  }
}
