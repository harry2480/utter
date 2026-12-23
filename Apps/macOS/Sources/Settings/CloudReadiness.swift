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
  let form: SettingsForm

  /// 足りないもの。空なら使える。キーやサインインの状態をまだ確かめていなければ `nil`
  func missing(for use: CloudUse) -> [String]? {
    switch use {
    case .refinement(.localBasic):
      return []
    case .refinement(.claude):
      return claude(.textRefinement(.claude), model: form.refinementModel)
    case .editSelection:
      return claude(.editSelection(.claude), model: form.refinementModel)
    case .translation:
      let model =
        form.translationModelTier == .accurate
        ? TranslationPreferences.normalizedAccurateModel(form.translationAccurateModel)
        : form.refinementModel
      return claude(.translation(.claude), model: model)
    case .ask:
      let model = AskPreferences(model: form.askModel, usesAppStyle: form.askUsesAppStyle)
        .resolvedModel(refinementModel: form.refinementModel)
      return claude(.ask(.claude), model: model)
    case .refinement(.chatGPTSignIn):
      return chatGPTSignIn
    case .refinement(.openAIAPIKey):
      guard let openAIKey else { return nil }
      let model = form.openAIRefinementModel.trimmingCharacters(in: .whitespacesAndNewlines)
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
    case .signedIn: missing.append("ChatGPT プランの利用の許可")
    case .signedOut, .unavailable: missing.append("ChatGPT へのサインイン")
    }
    if form.chatGPTRefinementModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      missing.append("モデル")
    }
    return missing + permission(.textRefinement(.chatGPT))
  }

  private func key(_ name: String, _ status: APIKeySettingsModel.Status) -> [String] {
    status == .saved ? [] : [name]
  }

  private func permission(_ transmission: CloudTransmission) -> [String] {
    consent.allows(transmission) ? [] : ["送信の許可"]
  }

  /// 月の上限を決めているときだけ、そのモデルの単価が要る（AI-04, AI-05）
  private func price(of model: String) -> [String] {
    let hasLimit =
      form.legacyBudget != nil
      || !form.budgetLimit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    guard hasLimit else { return [] }
    let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
    let isListed = form.priceRows.contains {
      $0.model.trimmingCharacters(in: .whitespacesAndNewlines) == name
    }
    return isListed && form.priceUpdatedOn != nil ? [] : ["\(name) の単価と更新日"]
  }
}
