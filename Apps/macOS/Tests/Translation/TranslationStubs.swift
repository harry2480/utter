import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳の送信の Stub。決めた出来事（または送らない理由）を返し、受け取った依頼と入力先の判定を記録する。ネットワークに出ない
@MainActor
final class StubTranslationRequestSender: TranslationRequestSending {
  var storedPreferences = TranslationPreferences()
  var translationContext = TranslationContext(style: .concise, dictionaryTerms: ["utter"])
  /// 送らない理由。`nil` なら `events` を返す
  var unavailable: TranslationProblem?
  /// 依頼ごとに返す出来事
  var events: (TranslationRequest) -> [TranslationEvent] = { _ in [] }
  private(set) var requests: [TranslationRequest] = []
  private(set) var decisions: [SensitiveInputDecision] = []
  private(set) var rememberedTargets: [TextLanguage] = []

  func preferences() -> TranslationPreferences { storedPreferences }

  func rememberTarget(_ language: TextLanguage) {
    rememberedTargets.append(language)
    storedPreferences.lastTarget = language.rawValue
  }

  func context(forApp app: String?) async -> TranslationContext { translationContext }

  func send(
    _ request: TranslationRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision
  ) async -> TranslationSendStart {
    let decision = sensitivity()
    decisions.append(decision)
    if let unavailable { return .unavailable(unavailable) }
    guard decision.allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    requests.append(request)
    let events = events(request)
    return .started(
      StoppableAsyncStream(
        AsyncStream { continuation in
          for event in events { continuation.yield(event) }
          continuation.finish()
        }))
  }
}

/// 翻訳パネル・通知・退避の記録。本文は比較にだけ使う
@MainActor
final class StubTranslationPresenter: TranslationPresenting {
  enum Event: Equatable {
    case panel(TranslationPanelContent)
    case dismiss
    case notice(TranslationNotice)
    case fallback(String, SelectionReplacementFailure)
    case copy(String)
  }

  var events: [Event] = []

  var panels: [TranslationPanelContent] {
    events.compactMap { if case .panel(let content) = $0 { content } else { nil } }
  }

  var notices: [TranslationNotice] {
    events.compactMap { if case .notice(let notice) = $0 { notice } else { nil } }
  }

  var fallbacks: [Event] {
    events.filter { if case .fallback = $0 { true } else { false } }
  }

  var dismissed: Bool { events.contains(.dismiss) }

  func showPanel(_ content: TranslationPanelContent) { events.append(.panel(content)) }
  func dismissPanel() { events.append(.dismiss) }
  func showNotice(_ notice: TranslationNotice) { events.append(.notice(notice)) }
  func showFallback(text: String, cause: SelectionReplacementFailure) {
    events.append(.fallback(text, cause))
  }
  func copy(_ text: String) -> Bool {
    events.append(.copy(text))
    return true
  }
}
