import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// 質問の送信の Stub。決めた出来事（または送らない理由）を返し、受け取った依頼と前面の判定を記録する。ネットワークに出ない
@MainActor
final class StubAskRequestSender: AskRequestSending {
  var storedPreferences = AskPreferences()
  var appStyle: RefinementStyle? = .concise
  /// 送らない理由。`nil` なら `events` を返す
  var unavailable: AskProblem?
  /// 依頼ごとに返す出来事
  var events: (AskRequest) -> [AskEvent] = { _ in [.finished(AskAnswer(text: "回答", usage: nil))] }
  /// `true` なら `events` を流した後もストリームを閉じず、`openStream` から続きを流せるようにする
  var keepsOpen = false
  private(set) var openStream: AsyncStream<AskEvent>.Continuation?
  private(set) var requests: [AskRequest] = []
  private(set) var decisions: [SensitiveInputDecision] = []
  private(set) var styleQueries: [String?] = []

  func preferences() -> AskPreferences { storedPreferences }

  func style(forApp app: String?) -> RefinementStyle? {
    styleQueries.append(app)
    return storedPreferences.usesAppStyle ? appStyle : nil
  }

  func send(
    _ request: AskRequest,
    sensitivity: @escaping @MainActor @Sendable () -> SensitiveInputDecision
  ) async -> AskSendStart {
    let decision = sensitivity()
    decisions.append(decision)
    if let unavailable { return .unavailable(unavailable) }
    guard decision.allowsCloudTransmission else { return .unavailable(.sensitiveInput) }
    requests.append(request)
    let (stream, continuation) = AsyncStream.makeStream(of: AskEvent.self)
    for event in events(request) { continuation.yield(event) }
    if keepsOpen {
      openStream = continuation
    } else {
      continuation.finish()
    }
    return .started(StoppableAsyncStream(stream))
  }
}

/// 質問の履歴の Stub。保存した会話をメモリに持つ（`AskHistoryStore` の保存の条件は持たない）
@MainActor
final class StubAskHistory: AskHistoryAccess {
  var isEnabled = false
  private(set) var records: [(conversation: AskConversation, decision: SensitiveInputDecision)] =
    []
  /// 探したときに返す会話
  var stored: [AskConversation] = []
  private(set) var queries: [String] = []
  private(set) var removed: [UUID] = []
  /// `true` の間は、保存を `releaseRecords()` まで待たせる（保存と削除の順序を確かめる）
  var holdsRecords = false
  private var heldRecords: [CheckedContinuation<Void, Never>] = []

  /// 待たせている保存の数
  var heldRecordCount: Int { heldRecords.count }

  /// 待たせている保存を進め、この後の保存は待たせない
  func releaseRecords() {
    holdsRecords = false
    let held = heldRecords
    heldRecords = []
    for continuation in held { continuation.resume() }
  }
  /// 保存した会話を、探したときに返す会話にも入れる
  var savesToStored = false

  /// 全削除の世代。`removeAll()` で進める
  let removalGate = InputHistoryRemovalGate()

  func currentGeneration() -> InputHistoryRemovalGate.Generation {
    removalGate.current
  }

  /// 設定画面から履歴をすべて消したとき（世代を進め、探したときに返す会話を空にする）
  func removeAll() throws {
    try AskHistoryStore(database: UtterDatabase.inMemory(), removalGate: removalGate).removeAll()
    stored = []
  }

  func record(
    _ conversation: AskConversation, startDecision: SensitiveInputDecision,
    generation: InputHistoryRemovalGate.Generation
  ) async {
    if holdsRecords {
      await withCheckedContinuation { heldRecords.append($0) }
    }
    records.append((conversation, startDecision))
    if savesToStored {
      stored.removeAll { $0.id == conversation.id }
      stored.insert(conversation, at: 0)
    }
  }

  func conversations(matching query: String) async -> [AskConversation] {
    queries.append(query)
    let results = stored
    if holdsSearches {
      await withCheckedContinuation { heldSearches.append($0) }
    }
    return results
  }

  /// `true` の間は、検索の結果を `releaseSearches()` まで返さない（返したときは、探し始めたときの結果を返す）
  var holdsSearches = false
  private var heldSearches: [CheckedContinuation<Void, Never>] = []

  /// 結果を返すのを待たせている検索の数
  var heldSearchCount: Int { heldSearches.count }

  /// 待たせている検索に結果を返させ、この後の検索は待たせない
  func releaseSearches() {
    holdsSearches = false
    resumeHeldSearches()
  }

  /// 待たせている検索に結果を返させる。この後の検索も待たせる
  func resumeHeldSearches() {
    let held = heldSearches
    heldSearches = []
    for continuation in held { continuation.resume() }
  }

  func remove(_ id: UUID) async -> Bool {
    removed.append(id)
    stored.removeAll { $0.id == id }
    return true
  }
}

@MainActor
final class StubAskAppNaming: AskAppNaming {
  func displayName(forApp app: String) -> String? { "Chat" }
}

@MainActor
final class StubAskClipboard: AskClipboardReading {
  var text: String?
  private(set) var reads = 0

  func readText() -> String? {
    reads += 1
    return text
  }
}

/// 回答の挿入の Stub。入れた文字列と記録した入力欄を残し、決めた結果を返す
@MainActor
final class StubAskInserter: AskInserting {
  var result: InsertionResult = .verified(.accessibility)
  private(set) var inserted: [(text: String, target: InsertionTargetID?)] = []
  /// 入れるときに呼ぶ（パネルを閉じた後かを確かめる）
  var onInsert: (() -> Void)?

  /// `true` の間は、入れ終えるのを `releaseInsertion()` まで待たせる（入れている途中の操作を確かめる）
  var holdsInsertion = false
  private var waitingInsertion: CheckedContinuation<Void, Never>?

  func releaseInsertion() {
    holdsInsertion = false
    waitingInsertion?.resume()
    waitingInsertion = nil
  }

  func insert(_ text: String, recordedTarget: InsertionTargetID?) async -> InsertionReport {
    onInsert?()
    inserted.append((text, recordedTarget))
    if holdsInsertion {
      await withCheckedContinuation { waitingInsertion = $0 }
    }
    return InsertionReport(outcome: .finished(result), attempts: [result], clipboardRestore: nil)
  }
}

/// 聞くパネル・通知の記録。本文は比較にだけ使う
@MainActor
final class StubAskPresenter: AskPresenting {
  enum Event: Equatable {
    case panel(AskPanelContent)
    case dismiss
    case bringToFront
    case notice(AskNotice)
    case copy(String)
  }

  var events: [Event] = []

  var panels: [AskPanelContent] {
    events.compactMap { if case .panel(let content) = $0 { content } else { nil } }
  }

  var notices: [AskNotice] {
    events.compactMap { if case .notice(let notice) = $0 { notice } else { nil } }
  }

  var dismissed: Bool { events.contains(.dismiss) }

  func showPanel(_ content: AskPanelContent) { events.append(.panel(content)) }
  /// `true` にすると、パネルが外を押して後ろへ下がっている扱いにする（`bringPanelToFront` で戻して `false` に戻す）
  var panelLowered = false
  func bringPanelToFront() -> Bool {
    guard panelLowered else { return false }
    panelLowered = false
    events.append(.bringToFront)
    return true
  }
  func dismissPanel() { events.append(.dismiss) }
  func showNotice(_ notice: AskNotice) { events.append(.notice(notice)) }
  func copy(_ text: String) -> Bool {
    events.append(.copy(text))
    return true
  }
}
