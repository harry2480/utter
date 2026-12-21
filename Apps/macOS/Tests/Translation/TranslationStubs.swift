import Foundation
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
  /// `true` なら `events` を流した後もストリームを閉じず、`openStream` から続きを流せるようにする
  var keepsOpen = false
  private(set) var openStream: AsyncStream<TranslationEvent>.Continuation?
  private(set) var requests: [TranslationRequest] = []
  private(set) var decisions: [SensitiveInputDecision] = []
  private(set) var rememberedTargets: [TextLanguage] = []
  private(set) var rememberedSituations: [String] = []

  func preferences() -> TranslationPreferences { storedPreferences }

  func rememberTarget(_ language: TextLanguage) {
    rememberedTargets.append(language)
    storedPreferences.lastTarget = language.rawValue
  }

  func rememberSituation(_ situation: String) {
    rememberedSituations.append(situation)
    storedPreferences.rememberSituation(situation)
  }

  private(set) var rememberedKeyPhrasesExpanded: [Bool] = []

  func rememberKeyPhrasesExpanded(_ expanded: Bool) {
    rememberedKeyPhrasesExpanded.append(expanded)
    storedPreferences.keyPhrasesExpanded = expanded
  }

  private(set) var rememberedPageReadingConfirmed = 0
  /// 確認を保存できるか。`false` なら保存に失敗したときのように、保存済みの値を変えない
  var savesPageReadingConfirmation = true

  func rememberPageReadingConfirmed() {
    rememberedPageReadingConfirmed += 1
    guard savesPageReadingConfirmation else { return }
    storedPreferences.pageReadingConfirmed = true
  }

  func rememberWritingStyles(_ settings: TranslationWritingStyleSettings) {
    storedPreferences.writingStyles = settings
  }

  private(set) var rememberedAdjustOptions: [TranslationAdjustOptions] = []

  func rememberAdjustOptions(_ options: TranslationAdjustOptions) {
    rememberedAdjustOptions.append(options)
    options.apply(to: &storedPreferences)
  }

  func context(forApp app: String?) async -> TranslationContext { translationContext }

  func send(
    _ request: TranslationRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision,
    didRecord: @escaping @MainActor () -> Void
  ) async -> TranslationSendStart {
    let decision = sensitivity()
    decisions.append(decision)
    if let unavailable { return .unavailable(unavailable) }
    guard decision.allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    requests.append(request)
    let (stream, continuation) = AsyncStream.makeStream(of: TranslationEvent.self)
    // 本番と同じく、ストリームが終わったら（止めたときも）費用の記録を終えた知らせを出す
    continuation.onTermination = { _ in Task { @MainActor in didRecord() } }
    for event in events(request) { continuation.yield(event) }
    if keepsOpen {
      openStream = continuation
    } else {
      continuation.finish()
    }
    return .started(StoppableAsyncStream(stream))
  }

  /// 続きの質問（TRN-17）で送らない理由。`nil` なら `followUpEvents` を返す
  var followUpUnavailable: TranslationProblem?
  /// 続きの質問ごとに返す出来事
  var followUpEvents: (TranslationFollowUpRequest) -> [TranslationFollowUpEvent] = { _ in [] }
  /// `true` なら `followUpEvents` を流した後もストリームを閉じず、`openFollowUpStream` から続きを流せるようにする
  var keepsFollowUpOpen = false
  private(set) var openFollowUpStream: AsyncStream<TranslationFollowUpEvent>.Continuation?
  private(set) var followUpRequests: [TranslationFollowUpRequest] = []
  private(set) var followUpDecisions: [SensitiveInputDecision] = []

  func sendFollowUp(
    _ request: TranslationFollowUpRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision,
    didRecord: @escaping @MainActor () -> Void
  ) async -> TranslationFollowUpSendStart {
    let decision = sensitivity()
    followUpDecisions.append(decision)
    if let followUpUnavailable { return .unavailable(followUpUnavailable) }
    guard decision.allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    followUpRequests.append(request)
    let (stream, continuation) = AsyncStream.makeStream(of: TranslationFollowUpEvent.self)
    // 本番と同じく、並びが終わった（読む側が止めたときも）後に費用の記録を終えたと知らせる
    continuation.onTermination = { _ in Task { @MainActor in didRecord() } }
    for event in followUpEvents(request) { continuation.yield(event) }
    if keepsFollowUpOpen {
      openFollowUpStream = continuation
    } else {
      continuation.finish()
    }
    return .started(StoppableAsyncStream(stream))
  }
}

/// 翻訳パネル・通知・退避の記録。本文は比較にだけ使う
@MainActor
final class StubTranslationPresenter: TranslationPresenting {
  enum Event: Equatable {
    case panel(TranslationPanelContent)
    case empty(TextLanguage)
    case history(TranslationHistoryList)
    case usage(String?)
    case dismiss
    case bringToFront
    case endEditing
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

  /// 最後に出した履歴の一覧
  var lastHistory: TranslationHistoryList? {
    events.compactMap { if case .history(let list) = $0 { list } else { nil } }.last
  }

  /// 空の状態を出した回数
  var emptyCount: Int {
    events.filter { if case .empty = $0 { true } else { false } }.count
  }

  func showPanel(_ content: TranslationPanelContent) { events.append(.panel(content)) }
  func showEmpty(target: TextLanguage, keepsSituation: Bool) {
    events.append(.empty(target))
  }
  func showHistory(_ history: TranslationHistoryList) { events.append(.history(history)) }
  func showUsage(_ text: String?) { events.append(.usage(text)) }
  /// 出した調整パネルの値（TRN-16）。ほかの出来事の並びを変えないよう、別に記録する
  private(set) var adjustOptions: [TranslationAdjustOptions] = []
  func showAdjustOptions(_ options: TranslationAdjustOptions) { adjustOptions.append(options) }
  private(set) var writingStyles: [TranslationWritingStyleSettings] = []
  func showWritingStyles(_ settings: TranslationWritingStyleSettings) {
    writingStyles.append(settings)
  }
  /// `true` にすると、パネルが外を押して後ろへ下がっている扱いにする（`bringPanelToFront` で戻して `false` に戻す）
  var panelLowered = false
  var isPanelLowered: Bool { panelLowered }
  func bringPanelToFront() -> Bool {
    guard panelLowered else { return false }
    panelLowered = false
    events.append(.bringToFront)
    return true
  }
  func endEditing() { events.append(.endEditing) }
  func dismissPanel() { events.append(.dismiss) }
  /// 本体ウィンドウの中に出しているか（TRN-14）
  private(set) var isInMainWindow = false
  func attachToMainWindow(leave: @escaping @MainActor () -> Void) { isInMainWindow = true }
  func detachFromMainWindow() -> Bool {
    defer { isInMainWindow = false }
    return isInMainWindow
  }
  func showNotice(_ notice: TranslationNotice) { events.append(.notice(notice)) }
  func showFallback(text: String, cause: SelectionReplacementFailure) {
    events.append(.fallback(text, cause))
  }
  func copy(_ text: String) -> Bool {
    events.append(.copy(text))
    return true
  }
}

/// 読み上げの Stub（#443）。読み上げた文字列・言語と止めた回数を記録する。
/// 受け取った「読み終えた」の通知は残しておき、テストから遅れて届いたことにもできる
@MainActor
final class StubTranslationSpeaker: TranslationSpeaking {
  /// 声がある言語
  var voices: Set<TextLanguage> = [.japanese, .english]
  private(set) var spoken: [(text: String, language: TextLanguage)] = []
  private(set) var stopCount = 0
  /// 読み上げるたびに受け取った「読み終えた」の通知（古い順）
  private(set) var finishes: [@MainActor () -> Void] = []

  func canSpeak(_ language: TextLanguage) -> Bool { voices.contains(language) }

  func speak(
    _ text: String, in language: TextLanguage, onFinish: @escaping @MainActor () -> Void
  ) {
    spoken.append((text, language))
    finishes.append(onFinish)
  }

  func stop() {
    stopCount += 1
  }
}

/// 翻訳の履歴の Stub（TRN-12）。保存した件と入力先の判定を覚え、`TranslationHistoryStore` と同じく機密入力・無効では残さない
@MainActor
final class StubTranslationHistory: TranslationHistoryAccess {
  var isEnabled = true
  /// 書き込みを `resumeWrites()` まで待たせる（書き込みを一覧に読み込む前の間を模す）
  var pausesWrites = false
  private var pausedWrites: [CheckedContinuation<Void, Never>] = []

  /// 待たせている書き込みのうち、最初の1つだけを進める
  func resumeFirstWrite() {
    guard !pausedWrites.isEmpty else { return }
    pausedWrites.removeFirst().resume()
  }

  func resumeWrites() {
    pausesWrites = false
    let paused = pausedWrites
    pausedWrites = []
    for continuation in paused { continuation.resume() }
  }
  private(set) var stored: [TranslationHistoryEntry] = []
  private(set) var decisions: [SensitiveInputDecision] = []
  private let gate = InputHistoryRemovalGate()

  func currentGeneration() -> InputHistoryRemovalGate.Generation { gate.current }

  func record(
    _ entry: TranslationHistoryEntry, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation
  ) async -> TranslationHistorySkipReason? {
    if pausesWrites {
      await withCheckedContinuation { pausedWrites.append($0) }
    }
    decisions.append(startDecision)
    // 保存層と同じく、書き込みの時点で無効・機密入力で始めた・翻訳を始めた後に全部消していれば書き込まない
    guard isEnabled else { return .disabled }
    guard startDecision.allowsHistory else { return .sensitiveInput }
    guard generation == gate.current else { return .removedAll }
    stored.removeAll { $0.id == entry.id }
    stored.insert(entry, at: 0)
    return nil
  }

  /// `false` なら読み込みに失敗する（`nil` を返す）
  var entriesSucceed = true

  func entries() async -> [TranslationHistoryEntry]? {
    guard isEnabled else { return [] }
    return entriesSucceed ? stored : nil
  }

  private(set) var removedIDs: [UUID] = []

  /// `false` なら消すのに失敗する（保存層に書き込めない）
  var removeSucceeds = true

  func remove(_ id: UUID) async -> Bool {
    removedIDs.append(id)
    guard removeSucceeds else { return false }
    stored.removeAll { $0.id == id }
    return true
  }

  /// 保存層が期限切れなどで消した件として外す
  func expire(_ id: UUID) { stored.removeAll { $0.id == id } }

  /// 保存済みの件として置く（開き直しのテスト用）
  func seed(_ entry: TranslationHistoryEntry) { stored.insert(entry, at: 0) }

  /// 設定の「履歴を消す」と同じく、全削除の世代を進めてから全部消す（世代はパッケージの外から進められないため、保存層の全削除を使う）
  func removeAll() throws {
    try TranslationHistoryStore(database: UtterDatabase.inMemory(), removalGate: gate).removeAll()
    stored.removeAll()
  }
}

/// 今月の推定費用の Stub
@MainActor
final class StubTranslationUsage: TranslationUsageReading {
  var text: String?
  private(set) var reads = 0
  func monthlyCostText() async -> String? {
    reads += 1
    return text
  }
}

/// 気軽に聞くから渡した選択で、入力欄を比べた回数（ASK-09, #447）
@MainActor
final class HandoffChecks {
  var count = 0
}
