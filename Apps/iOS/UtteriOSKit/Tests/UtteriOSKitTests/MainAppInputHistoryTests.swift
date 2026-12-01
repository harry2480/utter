import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// iOS の本体アプリの入力履歴（iOS-HIST-01〜03・05, iAC-19・21）。
/// データベースは一時ディレクトリのファイル、共有結果と控えも一時ディレクトリに置く
@MainActor
struct MainAppInputHistoryTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let opener: InputHistoryDatabaseOpener
  private let clock = TestDate(Date(timeIntervalSince1970: 1_800_000_000))
  private let recorder = FakeRecorder()
  private let spoken = "えーと明日の会議は10時からです"
  private static let day: TimeInterval = 24 * 60 * 60

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    opener = InputHistoryDatabaseOpener(directory: directory.url.appending(path: "History"))
  }

  private var start: Date { Date(timeIntervalSince1970: 1_800_000_000) }
  private var sharedResults: SharedResultStore {
    SharedResultStore(directory: directory.url.appending(path: "SharedResults"))
  }
  private var receipts: SharedResultInsertionReceiptStore {
    SharedResultInsertionReceiptStore(directory: directory.url.appending(path: "Receipts"))
  }

  private func makeHistory() -> MainAppInputHistory {
    let suiteName = temporaryDefaults.suiteName
    let opener = opener
    let clock = clock
    return MainAppInputHistory(
      settingsStore: settingsStore,
      loadSettings: { AppSettingsStore(defaults: UserDefaults(suiteName: suiteName)!).load() },
      database: { try opener.database() }, sharedResults: sharedResults, receipts: receipts,
      now: { clock.now }, missingGracePeriod: 30)
  }

  private func setHistory(enabled: Bool, retention: InputHistoryRetention = .default) throws {
    var settings = settingsStore.load()
    settings.historyEnabled = enabled
    settings.historyRetention = retention
    try settingsStore.save(settings)
  }

  private func entries() throws -> [InputHistoryEntry] {
    try InputHistoryStore(database: opener.database()).entries()
  }

  private func makeCandidate(
    _ text: String = "明日の会議は10時からです。", raw: String? = "えーと明日の会議は10時からです",
    session: SessionID = SessionID(), outcome: InputHistoryRefinementOutcome = .refined
  ) -> InputHistoryCandidate {
    InputHistoryCandidate(
      sessionID: session, text: text, rawText: raw, refinementOutcome: outcome,
      securedAt: clock.now)
  }

  /// 共有結果を保存する（挿入を待つ結果）
  private func saveSharedResult(_ session: SessionID, ttl seconds: Double = 600) async throws {
    try await sharedResults.save(
      SharedResult(
        sessionID: session, text: "明日の会議は10時からです。", createdAt: clock.now,
        configuration: try SharedResultConfiguration(timeToLive: .seconds(seconds))),
      expectedRevision: nil)
  }

  // MARK: 保存

  @Test("iOS-HIST-02, iAC-19: 履歴がオンなら、確保した結果の整形後の文・認識したままの文・日時・区分を保存する")
  func savesSecuredResult() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()

    history.resultSecured(makeCandidate(session: session), waitsForInsertion: false)
    await history.waitForWrites()

    #expect(
      try entries() == [
        InputHistoryEntry(
          sessionID: session, text: "明日の会議は10時からです。", createdAt: start,
          rawText: "えーと明日の会議は10時からです", refinementOutcome: .refined)
      ])
  }

  @Test("iOS-HIST-01: 既定（オフ）では保存せず、データベースも開かない")
  func doesNotSaveByDefault() async throws {
    let history = makeHistory()

    history.resultSecured(makeCandidate(), waitsForInsertion: false)
    await history.waitForWrites()

    #expect(!FileManager.default.fileExists(atPath: opener.fileURL.path))
  }

  @Test("iOS-HIST-01: 確保した後、保存の直前にオフにしていたら保存しない")
  func rereadsSettingBeforeSaving() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()

    history.resultSecured(makeCandidate(), waitsForInsertion: false)
    // 保存の書き込みが始まる前にオフにする
    try setHistory(enabled: false)
    await history.waitForWrites()

    #expect(try entries().isEmpty)
  }

  @Test("iOS-HIST-03: 確保した後に全削除したら、その結果を書き込まない")
  func doesNotWriteAfterRemovingAll() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let model = try await history.screenModel()
    await model.open()

    history.resultSecured(makeCandidate(), waitsForInsertion: false)
    await model.removeAll()
    await history.waitForWrites()

    #expect(try entries().isEmpty)
    #expect(model.entries.isEmpty)
    // 全削除の後に確保した結果は保存する
    history.resultSecured(makeCandidate("全削除の後の文"), waitsForInsertion: false)
    await history.waitForWrites()
    #expect(try entries().map(\.text) == ["全削除の後の文"])
  }

  @Test("iOS-HIST-03: 保存の前に、保存期間を過ぎた履歴を消す")
  func removesExpiredBeforeSaving() async throws {
    try setHistory(enabled: true, retention: .sevenDays)
    let history = makeHistory()
    let old = SessionID()
    let store = InputHistoryStore(database: try opener.database())
    try store.record(
      "8日前の文", rawText: nil, refinementOutcome: .refined, session: old,
      at: start.addingTimeInterval(-8 * Self.day), generation: store.removalGate.current,
      historyEnabled: { true })

    history.resultSecured(makeCandidate("今日の文"), waitsForInsertion: false)
    await history.waitForWrites()

    #expect(try entries().map(\.text) == ["今日の文"])
  }

  @Test("iOS-HIST-03: 起動時に保存期間を過ぎた履歴を消す。オフのときはデータベースを開かない")
  func removesExpiredOnLaunch() async throws {
    let history = makeHistory()
    await history.removeExpired()
    #expect(!FileManager.default.fileExists(atPath: opener.fileURL.path))

    try setHistory(enabled: true, retention: .thirtyDays)
    let store = InputHistoryStore(database: try opener.database())
    for (text, days) in [("40日前", 40.0), ("20日前", 20.0)] {
      try store.record(
        text, rawText: nil, refinementOutcome: .refined, session: SessionID(),
        at: start.addingTimeInterval(-days * Self.day), generation: store.removalGate.current,
        historyEnabled: { true })
    }

    await history.removeExpired()

    #expect(try entries().map(\.text) == ["20日前"])
  }

  // MARK: 閉じても録音を続けた録音（iAC-21）

  @Test("iAC-21: 挿入を待つ結果は、キーボードが挿入した控えが届くまで保存せず、届いたら保存して控えを消す")
  func waitsForInsertionReceipt() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session)

    history.resultSecured(makeCandidate(session: session), waitsForInsertion: true)
    await history.settle()
    await history.waitForWrites()
    #expect(try entries().isEmpty)
    #expect(history.pendingCount == 1)

    // キーボードが入れた（控えを書き、結果を消した）
    try await receipts.record(session)
    try await sharedResults.delete(sessionID: session)
    await history.settle()
    await history.waitForWrites()

    #expect(try entries().map(\.sessionID) == [session])
    #expect(history.pendingCount == 0)
    #expect(try await receipts.sessionIDs().isEmpty)
  }

  @Test("iAC-21: 挿入を待つ結果は、キーボードの「入っていた」の控えでも保存する")
  func savesAfterConfirmingInserted() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session)
    history.resultSecured(makeCandidate(session: session), waitsForInsertion: true)
    // 待っている印を書き終えてからキーボードが操作する
    await history.waitForWrites()

    // 挿入を確かめられず、その後「入っていた」を選んだ
    let keyboard = SharedResultInsertionCoordinator(
      store: sharedResults, inserter: UnconfirmedInserter(), receipts: receipts,
      now: { [clock] in clock.now })
    #expect(
      try await keyboard.insert(sessionID: session, isStillTarget: { true }) == .insertionUnknown)
    await history.settle()
    #expect(try entries().isEmpty)
    #expect(try await keyboard.confirmInserted(sessionID: session) == .dismissed)
    await history.settle()
    await history.waitForWrites()

    #expect(try entries().map(\.sessionID) == [session])
  }

  @Test("iAC-21: 控えのないまま結果が消えた（「消す」）ら、少し待ってから捨て、後から控えが来ても保存しない")
  func dropsDiscardedResult() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session)
    history.resultSecured(makeCandidate(session: session), waitsForInsertion: true)

    let keyboard = SharedResultInsertionCoordinator(
      store: sharedResults, inserter: UnconfirmedInserter(), receipts: receipts,
      now: { [clock] in clock.now })
    #expect(try await keyboard.discard(sessionID: session) == .dismissed)
    await history.settle()
    // 控えが遅れて届く間は待つ
    #expect(history.pendingCount == 1)
    clock.set(start.addingTimeInterval(31))
    await history.settle()
    #expect(history.pendingCount == 0)

    try await receipts.record(session)
    await history.settle()
    await history.waitForWrites()
    #expect(try entries().isEmpty)
  }

  @Test("iAC-21: 挿入しないまま期限切れになった結果は保存しない")
  func dropsExpiredResult() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session, ttl: 60)
    history.resultSecured(makeCandidate(session: session), waitsForInsertion: true)

    clock.set(start.addingTimeInterval(61))
    await history.settle()

    #expect(history.pendingCount == 0)
    try await receipts.record(session)
    await history.settle()
    await history.waitForWrites()
    #expect(try entries().isEmpty)
  }

  @Test("iOS-HIST-01: 挿入を待つ間に履歴をオフにしたら、待っていた結果を捨てる")
  func dropsPendingWhenDisabled() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session)
    history.resultSecured(makeCandidate(session: session), waitsForInsertion: true)

    try setHistory(enabled: false)
    try await receipts.record(session)
    await history.settle()
    await history.waitForWrites()

    #expect(history.pendingCount == 0)
    #expect(try entries().isEmpty)
    #expect(try await receipts.sessionIDs().isEmpty)
  }

  @Test("iAC-21: 待っている結果を直したら、直した結果の控えを元の発話の控えとして受け付け、元の発話の内容を保存する")
  func savesOriginalWhenReplacedResultIsInserted() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let original = SessionID()
    let replacement = SessionID()
    try await saveSharedResult(original)
    history.resultSecured(makeCandidate("元の発話", session: original), waitsForInsertion: true)

    // 直した結果を保存し、元の結果を消した
    try await saveSharedResult(replacement)
    history.resultReplaced(original, by: replacement)
    try await sharedResults.delete(sessionID: original)
    await history.waitForWrites()
    #expect(try await receipts.expectedSessionIDs() == [replacement])
    clock.set(start.addingTimeInterval(60))
    await history.settle()
    // 元の結果が消えても、直した結果を待ち続ける
    #expect(history.pendingCount == 1)

    let keyboard = SharedResultInsertionCoordinator(
      store: sharedResults, inserter: ConfirmedInserter(), receipts: receipts,
      now: { [clock] in clock.now })
    #expect(try await keyboard.insert(sessionID: replacement, isStillTarget: { true }) == .inserted)
    await history.settle()
    await history.waitForWrites()

    let saved = try entries()
    #expect(saved.map(\.sessionID) == [original])
    #expect(saved.map(\.text) == ["元の発話"])
    #expect(try await receipts.sessionIDs().isEmpty)
    #expect(try await receipts.expectedSessionIDs().isEmpty)
  }

  @Test("iAC-21: 履歴がオフなら待っている印を書かず、キーボードは入れても控えを書かない")
  func writesNoMarksWhenDisabled() async throws {
    let history = makeHistory()
    let session = SessionID()
    try await saveSharedResult(session)

    history.prepareToWaitForInsertion(session)
    await history.waitForWrites()
    let keyboard = SharedResultInsertionCoordinator(
      store: sharedResults, inserter: ConfirmedInserter(), receipts: receipts,
      now: { [clock] in clock.now })
    #expect(try await keyboard.insert(sessionID: session, isStillTarget: { true }) == .inserted)

    #expect(try await receipts.expectedSessionIDs().isEmpty)
    #expect(try await receipts.sessionIDs().isEmpty)
  }

  @Test("iAC-21: 結果を確保しないまま終わった録音の印と、前の起動の印・控えは消す")
  func removesStaleMarks() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let failed = SessionID()
    let leftover = SessionID()
    try await receipts.expect(leftover)
    try await receipts.record(leftover)

    history.prepareToWaitForInsertion(failed)
    await history.waitForWrites()
    #expect(try await receipts.expectedSessionIDs() == [failed, leftover])
    history.stopWaitingForInsertion(failed)
    await history.settle()

    #expect(try await receipts.expectedSessionIDs().isEmpty)
    #expect(try await receipts.sessionIDs().isEmpty)
  }

  // MARK: 置き場所

  @Test("iOS-HIST-05: 専用のファイルに置き、ディレクトリとファイルを端末のバックアップから外す")
  func databaseIsExcludedFromBackup() throws {
    _ = try opener.database()

    #expect(opener.fileURL.lastPathComponent == InputHistoryDatabaseOpener.fileName)
    #expect(
      opener.fileURL.deletingLastPathComponent().path
        == directory.url.appending(path: "History").path)
    for url in [opener.fileURL, opener.fileURL.deletingLastPathComponent()] {
      let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
      #expect(values.isExcludedFromBackup == true)
    }
  }

  @Test("iOS-HIST-05: 同じファイルを2つの接続で開かない（同じ接続を返す）")
  func opensOnce() throws {
    let first = try opener.database()
    let store = InputHistoryStore(database: first)
    try store.record(
      "一件目", rawText: nil, refinementOutcome: .refined, session: SessionID(), at: start,
      generation: store.removalGate.current, historyEnabled: { true })

    #expect(try InputHistoryStore(database: opener.database()).entries().count == 1)
  }

  @Test("iOS-HIST-05: 渡す結果の文字列表現とリフレクションに本文を出さない")
  func candidateHidesText() {
    let candidate = makeCandidate("秘密の会議", raw: "ひみつのかいぎ")
    for text in [candidate.description, String(reflecting: candidate), "\(candidate)"] {
      #expect(!text.contains("秘密"))
      #expect(!text.contains("ひみつ"))
    }
  }

  // MARK: 録音セッションとの結線

  private func makeRecordingModel(
    history: MainAppInputHistory, recognizer: any SpeechRecognizer
  ) -> RecordingSessionModel {
    let clock = clock
    return RecordingSessionModel(
      recorder: recorder, recognizer: recognizer,
      storage: SharedResultStorage(store: sharedResults, sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { clock.now }, history: history)
  }

  @Test("iOS-HIST-02: 本体アプリの録音は、共有結果に保存した時点で整形後の文と認識したままの文を残す")
  func recordingSessionSavesHistory() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let model = makeRecordingModel(
      history: history, recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]))

    await model.toggleRecording()
    recorder.emit(seconds: 1)
    await model.toggleRecording()
    #expect(await waitUntil { model.phase == .idle })
    await history.waitForWrites()

    let entry = try #require(try entries().first)
    #expect(entry.rawText == spoken)
    #expect(
      entry.text == LocalBasicRefiner().refine(RefinementRequest(text: spoken, mode: .natural)))
    #expect(entry.refinementOutcome == .refined)
  }

  @Test("iOS-HIST-02: Raw モードの録音は「整形した」ではなく Raw として、入れた文だけを残す")
  func rawModeRecordingIsSavedAsRaw() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let model = makeRecordingModel(
      history: history, recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]))
    model.refinementMode = .raw

    await model.toggleRecording()
    recorder.emit(seconds: 1)
    await model.toggleRecording()
    #expect(await waitUntil { model.phase == .idle })
    await history.waitForWrites()

    let entry = try #require(try entries().first)
    #expect(entry.refinementOutcome == .raw)
    #expect(entry.rawText == nil)
    #expect(entry.text == LocalBasicRefiner().refine(RefinementRequest(text: spoken, mode: .raw)))
  }

  @Test("iOS-HIST-02: 取り消した録音は保存しない")
  func cancelledRecordingIsNotSaved() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let recognizer = ManualSpeechRecognizer()
    let model = makeRecordingModel(history: history, recognizer: recognizer)

    await model.startRecording()
    recorder.emit(seconds: 1)
    let session = try #require(model.activeSessionID)
    model.stopRecording()
    model.cancel()
    recognizer.complete(session, text: spoken)
    try await Task.sleep(for: .milliseconds(50))
    await history.waitForWrites()

    #expect(model.phase == .idle)
    #expect(try entries().isEmpty)
  }

  @Test("iAC-21: 挿入を待たせた録音を手で直して入れたら、元の発話を履歴に残す")
  func heldRecordingReplacedByEditIsSaved() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let model = makeRecordingModel(
      history: history, recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]))
    let session = SessionID()
    await model.startRecording(sessionID: session)
    model.holdHistoryUntilInserted(session)
    recorder.emit(seconds: 1)
    model.stopRecording()
    #expect(await model.outcome(of: session) == .saved)

    let replaced = try #require(await model.replaceResult(session, with: "手で直した文"))
    await history.waitForWrites()
    #expect(try await receipts.expectedSessionIDs() == [replaced.sessionID])
    let keyboard = SharedResultInsertionCoordinator(
      store: sharedResults, inserter: ConfirmedInserter(), receipts: receipts,
      now: { [clock] in clock.now })
    #expect(
      try await keyboard.insert(sessionID: replaced.sessionID, isStillTarget: { true }) == .inserted
    )
    await model.prepareResults()
    await history.waitForWrites()

    let entry = try #require(try entries().first)
    #expect(entry.sessionID == session)
    #expect(entry.rawText == spoken)
  }

  @Test("iAC-21: 挿入を待たせた録音は、共有結果に保存しても控えが届くまで履歴に残さない")
  func heldRecordingWaitsForReceipt() async throws {
    try setHistory(enabled: true)
    let history = makeHistory()
    let model = makeRecordingModel(
      history: history, recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]))
    let session = SessionID()

    await model.startRecording(sessionID: session)
    model.holdHistoryUntilInserted(session)
    recorder.emit(seconds: 1)
    model.stopRecording()
    #expect(await model.outcome(of: session) == .saved)
    await history.waitForWrites()
    #expect(try entries().isEmpty)

    try await receipts.record(session)
    await model.prepareResults()
    await history.waitForWrites()
    #expect(try entries().map(\.sessionID) == [session])
  }
}

/// 挿入を確かめられる挿入の口（キーボードの代わり）
private struct ConfirmedInserter: SharedResultTextInserter {
  func insert(
    _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> SharedResultInsertionConfirmation {
    .confirmed
  }
}

/// 挿入を確かめられない挿入の口（キーボードの代わり）
private struct UnconfirmedInserter: SharedResultTextInserter {
  func insert(
    _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> SharedResultInsertionConfirmation {
    .unknown
  }
}

/// 整形できなかった録音と、待機セッションのキーボードが離れた録音（iOS-HIST-02, iAC-21）
@MainActor
struct InputHistoryRecordingFlowTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let recorder = FakeRecorder()
  private let keyStore = StubAPIKeyStore()
  private let spoken = "えーと明日の会議は10時からです"
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
  }

  @Test("iOS-HIST-02: 整形できなかったときは、認識したままの文だけを「整形できなかった」として残す")
  func savesRawTextWhenRefinementFails() async throws {
    let history = StubInputHistory()
    let createdAt = createdAt
    // API キーがなく、Claude で整形できない
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    let model = RecordingSessionModel(
      recorder: recorder, recognizer: StubSpeechRecognizer(steps: [.confirmed(spoken)]),
      cloudRefinement: CloudRefinement(
        settingsStore: settingsStore, apiKeyStore: keyStore,
        budgetSource: StubBudgetSource(budget: nil, unlimited: true),
        makeProvider: { _, _ in StubAIProvider(behavior: .respond("使わない")) },
        date: { createdAt }, sensitivity: { .allowedInput }, requiresCloud: true),
      storage: SharedResultStorage(
        store: SharedResultStore(directory: directory.url), sharing: .appGroup),
      copier: RecordingCopier(), sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { createdAt }, history: history)

    await model.startRecording()
    recorder.emit(seconds: 1)
    model.stopRecording()
    #expect(await waitUntil { model.failure != nil })

    #expect(history.secured.count == 1)
    let secured = try #require(history.secured.first)
    #expect(secured.candidate.text == spoken)
    #expect(secured.candidate.rawText == nil)
    #expect(secured.candidate.refinementOutcome == .notRefined)
    #expect(secured.waitsForInsertion == false)
  }

  @Test("iAC-21: 待機セッションでキーボードが離れた録音は、止める前に履歴の保存を挿入まで待たせる")
  func detachedStandbySessionHoldsHistory() async throws {
    let signals = StubStandbySignals()
    let audio = StubStandbyAudioSession()
    let capture = StubStandbyCapture()
    let clock = TestDate(createdAt)
    let session = SessionID()
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture,
      configuration: StandbySessionConfiguration(keepsRecordingWhenKeyboardCloses: true),
      date: { clock.now })
    #expect(await coordinator.startStandby())

    await signals.setCommand(
      StandbyCommand(sequence: 1, action: .start, sessionID: session, issuedAt: createdAt))
    clock.set(createdAt.addingTimeInterval(0.1))
    await coordinator.poll()
    clock.set(createdAt.addingTimeInterval(7))
    await coordinator.poll()
    #expect(coordinator.isRecordingDetached)

    await signals.setCommand(
      StandbyCommand(
        sequence: 2, action: .stop, sessionID: session, issuedAt: createdAt.addingTimeInterval(8))
    )
    clock.set(createdAt.addingTimeInterval(8))
    await coordinator.poll()

    #expect(capture.heldForHistory == [session])
    #expect(capture.finished == [session])
  }

  @Test("iOS-HIST-02: キーボードが離れなかった待機セッションの録音は、挿入を待たずに保存する")
  func attachedStandbySessionDoesNotHoldHistory() async throws {
    let signals = StubStandbySignals()
    let capture = StubStandbyCapture()
    let clock = TestDate(createdAt)
    let session = SessionID()
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: StubStandbyAudioSession(), capture: capture,
      configuration: StandbySessionConfiguration(keepsRecordingWhenKeyboardCloses: true),
      date: { clock.now })
    #expect(await coordinator.startStandby())

    await signals.setCommand(
      StandbyCommand(sequence: 1, action: .start, sessionID: session, issuedAt: createdAt))
    clock.set(createdAt.addingTimeInterval(0.1))
    await coordinator.poll()
    await signals.setCommand(
      StandbyCommand(
        sequence: 2, action: .stop, sessionID: session, issuedAt: createdAt.addingTimeInterval(1))
    )
    clock.set(createdAt.addingTimeInterval(1))
    await coordinator.poll()

    #expect(capture.heldForHistory.isEmpty)
    #expect(capture.finished == [session])
  }
}

/// 履歴へ渡されたものを記録する
@MainActor
final class StubInputHistory: InputHistoryRecording {
  struct Secured: Hashable {
    let candidate: InputHistoryCandidate
    let waitsForInsertion: Bool
  }

  private(set) var secured: [Secured] = []
  private(set) var settleCount = 0

  func prepareToWaitForInsertion(_ sessionID: SessionID) {}

  func resultSecured(_ candidate: InputHistoryCandidate, waitsForInsertion: Bool) {
    secured.append(Secured(candidate: candidate, waitsForInsertion: waitsForInsertion))
  }

  func resultReplaced(_ original: SessionID, by replacement: SessionID) {}

  func stopWaitingForInsertion(_ sessionID: SessionID) {}

  func settle() async {
    settleCount += 1
  }
}
