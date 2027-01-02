import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 話しながら入れる（iOS-13, iAC-22）。App Group の代わりに一時ディレクトリを使い、入力欄だけを差し替える。
@MainActor
struct KeyboardStreamingTests {
  private let directory = TemporaryDirectory()
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// 入力欄。話しながら入れる分と、止めた後に入れる残りの両方を受ける
  private final class Field: KeyboardStreamingField, SharedResultTextInserter {
    var text = ""
    var isUntouched = true
    private(set) var provisional = ""

    func showProvisional(_ text: String) -> Bool {
      guard isUntouched else { return false }
      provisional = text
      return true
    }

    /// 消すのを待つ間に起きること
    var whileClearing: (() async -> Void)?
    /// 消えたと確かめられない（反映が遅い・アプリが確定した）
    var failsToClear = false

    func clearProvisional() async -> Bool {
      await whileClearing?()
      guard isUntouched, !failsToClear else { return false }
      provisional = ""
      return true
    }

    func insertStreamed(_ text: String, isFirst: Bool) -> Bool {
      guard isFirst || isUntouched else { return false }
      provisional = ""
      self.text += text
      return true
    }

    /// この回数だけ確かめた後にカーソルが動く
    var checksBeforeMove: Int?

    func canContinueStreaming() -> Bool {
      if let remaining = checksBeforeMove {
        checksBeforeMove = remaining - 1
        return remaining > 0
      }
      return isUntouched
    }

    func insert(
      _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
    ) async -> SharedResultInsertionConfirmation {
      guard isStillTarget() else { return .unknown }
      provisional = ""
      self.text += text
      return .confirmed
    }
  }

  private struct Keyboard {
    let dictation: KeyboardStandbyDictation
    let coordinator: SharedResultInsertionCoordinator
  }

  private var signals: StandbySessionStore {
    StandbySessionStore(directory: directory.url.appendingPathComponent("standby"))
  }
  private var results: SharedResultStore {
    SharedResultStore(directory: directory.url.appendingPathComponent("results"))
  }

  private func keyboard(_ field: Field) -> Keyboard {
    let now = now
    let coordinator = SharedResultInsertionCoordinator(
      store: results, inserter: field, now: { now })
    return Keyboard(
      dictation: KeyboardStandbyDictation(
        signals: signals, inserter: coordinator, streamingField: field,
        streamProgress: signals, now: { now }),
      coordinator: coordinator)
  }

  private func host(
    _ phase: StandbyHostState.Phase, _ id: SessionID? = nil,
    mode: StandbyInsertionMode = .streaming, keeps: Bool = false
  ) async throws {
    try await signals.saveHostState(
      StandbyHostState(
        phase: phase, sessionID: id, updatedAt: now, insertionMode: mode,
        keepsRecordingWhenKeyboardCloses: keeps))
  }

  private func startRecording(
    _ dictation: KeyboardStandbyDictation, keeps: Bool = false
  ) async throws -> SessionID {
    try await host(.standby, keeps: keeps)
    await dictation.tick()
    await dictation.toggle()
    guard case .starting(let id) = dictation.state else {
      throw SharedResultStoreError.corruptedResult
    }
    try await host(.recording, id, keeps: keeps)
    await dictation.tick()
    return id
  }

  /// 止めて、本体アプリが全体の結果を保存し終えたところまで進める
  private func finish(
    _ dictation: KeyboardStandbyDictation, _ id: SessionID, text: String,
    mode: StandbyInsertionMode = .streaming
  ) async throws {
    await dictation.toggle()
    try await results.save(
      SharedResult(sessionID: id, text: text, createdAt: now), expectedRevision: nil)
    try await host(.done, id, mode: mode)
    await dictation.tick()
  }

  @Test("iAC-22: 確定した部分を順に入れ、止めたら残りだけを入れる。同じ全体を読み直しても二重に入れない")
  func streamsThenInsertsOnlyRemainder() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)

    await dictation.receiveStreamedText("明日の会議は", for: id)
    await dictation.receiveStreamedText("明日の会議は", for: id)
    #expect(field.text == "明日の会議は")
    await dictation.receiveStreamedText("明日の会議は10時から", for: id)
    #expect(field.text == "明日の会議は10時から")

    try await finish(dictation, id, text: "明日の会議は10時からです")
    #expect(field.text == "明日の会議は10時からです")
    #expect(dictation.state == .inserted)
    #expect(try await results.storedSessionIDs().isEmpty)
  }

  @Test("iAC-22: 止める前にすべて入れ終えていれば、何も足さずに終えて結果を消す")
  func nothingLeftAfterStop() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("終わりです", for: id)

    try await finish(dictation, id, text: "終わりです")
    #expect(field.text == "終わりです")
    #expect(dictation.state == .inserted)
    #expect(try await results.storedSessionIDs().isEmpty)
  }

  @Test("iOS-13: 録音中に確定した部分がなければ、止めた後に全体を自動で入れる")
  func insertsWholeResultWithoutStreamedText() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)

    try await finish(dictation, id, text: "短い発話")
    #expect(field.text == "短い発話")
    #expect(dictation.state == .inserted)
  }

  @Test(
    "iAC-22: 録音中か止めた後にカーソルが動いたら入れるのをやめ、残りだけを確かめる画面に出す",
    arguments: [true, false])
  func movedCaretLeavesRemainderForPreview(_ movesWhileRecording: Bool) async throws {
    let field = Field()
    let keyboard = keyboard(field)
    let dictation = keyboard.dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("前半、", for: id)

    field.isUntouched = false
    if movesWhileRecording {
      await dictation.receiveStreamedText("前半、中盤、", for: id)
      #expect(dictation.isStreamingStopped)
      // カーソルが戻っても、その録音ではもう入れない
      field.isUntouched = true
      await dictation.receiveStreamedText("前半、中盤、", for: id)
    }
    try await finish(dictation, id, text: "前半、中盤、後半")

    #expect(field.text == "前半、")
    #expect(dictation.state == .resultReady(id))
    guard case .insertable(let text, _) = try await keyboard.coordinator.preview(sessionID: id)
    else {
      Issue.record("残りを入れられる状態になっていない")
      return
    }
    #expect(text == "中盤、後半")
  }

  @Test("iOS-13: 閉じた後に作り直されたキーボードは続きを自動で入れず、入れ終えた分を除いた残りを一度だけ用意する")
  func recreatedKeyboardShowsOnlyRemainder() async throws {
    let first = Field()
    let id: SessionID
    do {
      let dictation = keyboard(first).dictation
      id = try await startRecording(dictation, keeps: true)
      await dictation.receiveStreamedText("前半、", for: id)
      await dictation.keyboardClosed()
    }

    let second = Field()
    let reopened = keyboard(second)
    await reopened.dictation.tick()
    #expect(reopened.dictation.state == .recording(id))
    await reopened.dictation.receiveStreamedText("前半、中盤、", for: id)
    #expect(second.text.isEmpty)

    try await finish(reopened.dictation, id, text: "前半、中盤、", mode: .preview)
    #expect(reopened.dictation.state == .resultReady(id))
    // 読み直しが重なっても、残りをさらに削らない
    #expect(await reopened.dictation.settleStreamedResult(id) == .remaining)
    #expect(try await results.load(sessionID: id)?.text == "中盤、")
  }

  @Test("iAC-22: 録音中から処理中を見ずに終わっても、残りを決める前に続きを入れるのをやめる")
  func stopsStreamingBeforeSettling() async throws {
    let dictation = keyboard(Field()).dictation
    let id = try await startRecording(dictation)
    var states: [KeyboardStandbyState] = []
    dictation.onChange = { states.append(dictation.state) }
    try await results.save(
      SharedResult(sessionID: id, text: "全体", createdAt: now), expectedRevision: nil)
    try await host(.done, id)
    await dictation.tick()
    #expect(states == [.processing(id), .inserted])
  }

  @Test("iAC-22: 結果から除くのに失敗しても入れ終えた量を失わず、次に除く")
  func failedSettlementIsRetried() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("前半、", for: id)

    // 結果がまだない
    #expect(await dictation.settleStreamedResult(id) == .unavailable)
    try await finish(dictation, id, text: "前半、後半")
    #expect(field.text == "前半、後半")
    #expect(dictation.state == .inserted)
  }

  @Test("iOS-13: 結果から除くのを待つ間にカーソルが動いたら、残りを自動で入れない")
  func caretMovedWhileSettling() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("前半、", for: id)

    // 1回目の確認（除いた後）は通り、入れる直前に動いている
    field.checksBeforeMove = 1
    try await finish(dictation, id, text: "前半、後半")
    #expect(field.text == "前半、")
    #expect(dictation.state == .insertionUnknown(id))
  }

  @Test("iOS-13: 作り直されたキーボードが入れ終えた量を読めなければ、入れ終えた分がないとはみなさない")
  func unreadableProgressIsNotZero() async throws {
    let id = SessionID()
    try await signals.saveStreamProgress(KeyboardStreamProgress(sessionID: id, insertedScalars: 2))
    try Data("壊れた".utf8).write(
      to: directory.url.appendingPathComponent("standby/stream-progress.json"))
    #expect(await keyboard(Field()).dictation.settleStreamedResult(id) == .unavailable)
  }

  @Test("iOS-13: 声で直す録音の文字は、話しながら入れない")
  func revisionDoesNotStream() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    try await host(.standby)
    await dictation.tick()
    await dictation.revise(SessionID())
    guard case .starting(let id) = dictation.state else {
      Issue.record("録音を始めていない")
      return
    }
    try await host(.recording, id)
    await dictation.tick()

    await dictation.receiveStreamedText("会議を打ち合わせに変えて", for: id)
    #expect(field.text.isEmpty)
  }

  @Test("iOS-13: まだ変わりうる部分は未確定として差し替え、確定したら入れる。止めたら未確定の分も結果から入れる")
  func replacesProvisionalText() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)

    await dictation.receiveStreamedText("", provisional: "あすの", for: id)
    #expect(field.text.isEmpty && field.provisional == "あすの")
    await dictation.receiveStreamedText("", provisional: "明日の会議", for: id)
    #expect(field.text.isEmpty && field.provisional == "明日の会議")
    await dictation.receiveStreamedText("明日の会議は", provisional: "10時", for: id)
    #expect(field.text == "明日の会議は" && field.provisional == "10時")

    try await finish(dictation, id, text: "明日の会議は10時です")
    #expect(field.text == "明日の会議は10時です" && field.provisional.isEmpty)
    #expect(dictation.state == .inserted)
  }

  @Test("iOS-13: 未確定の文字だけを出した後にカーソルが動いたら、止めた後に自動で入れず確かめる画面に出す")
  func stopsWhenMovedDuringProvisional() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("", provisional: "明日の", for: id)
    field.isUntouched = false

    try await finish(dictation, id, text: "明日の会議")
    #expect(field.text.isEmpty)
    #expect(dictation.state == .resultReady(id))
    // 残りの先頭がすでに入っているかもしれないことを知らせる
    #expect(dictation.isStreamingStopped)
  }

  @Test("iOS-13: 止めた後に未確定の文字が消えたと確かめられなければ、結果を確保せずに確かめる画面に出す")
  func previewsWhenProvisionalRemains() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("", provisional: "明日", for: id)
    field.failsToClear = true

    try await finish(dictation, id, text: "明日は休み")
    #expect(field.text.isEmpty)
    #expect(dictation.state == .resultReady(id))
    #expect(dictation.isStreamingStopped)
  }

  /// 結果を確保する間に、キーボードが閉じ始める
  @MainActor
  private final class ClosingInserter: KeyboardStandbyInserting {
    var isClosing = false
    var wasStillTarget: Bool?

    func insertResult(
      sessionID: SessionID, isStillTarget: @escaping SharedResultInsertionTargetCheck
    ) async throws -> SharedResultInsertionOutcome {
      isClosing = true
      let isTarget = isStillTarget()
      wasStillTarget = isTarget
      return isTarget ? .inserted : .insertionUnknown
    }
  }

  @Test("iOS-06: 結果を確保する間にキーボードが閉じ始めたら、表示が終わる前でも入れない")
  func doesNotInsertOnceClosingStarts() async throws {
    let inserter = ClosingInserter()
    let now = now
    let dictation = KeyboardStandbyDictation(
      signals: signals, inserter: inserter, canInsert: { !inserter.isClosing }, now: { now })
    let id = try await startRecording(dictation)

    try await finish(dictation, id, text: "明日", mode: .automatic)
    #expect(inserter.wasStillTarget == false)
  }

  @Test("iOS-13: 変わりうる部分がなくなったら消し、消すのを待つ間に止めたら、確定した分は止めた後に一度だけ入れる")
  func clearsProvisionalBeforeInserting() async throws {
    let field = Field()
    let dictation = keyboard(field).dictation
    let id = try await startRecording(dictation)
    await dictation.receiveStreamedText("", provisional: "えー", for: id)
    await dictation.receiveStreamedText("", provisional: "", for: id)
    #expect(field.provisional.isEmpty)

    await dictation.receiveStreamedText("", provisional: "明日", for: id)
    field.whileClearing = { await dictation.toggle() }
    await dictation.receiveStreamedText("明日は", provisional: "", for: id)
    #expect(field.text.isEmpty)

    try await results.save(
      SharedResult(sessionID: id, text: "明日は休み", createdAt: now), expectedRevision: nil)
    try await host(.done, id)
    await dictation.tick()
    #expect(field.text == "明日は休み")
  }

  @Test("iOS-13: 未確定の文字が入力欄に残っているかを、文脈に含めるアプリでも含めないアプリでも見分ける")
  func detectsProvisionalChanges() {
    let document = UUID()
    let base = KeyboardInsertionUndo(
      text: "", documentIdentifier: document, contextBeforeAfterInsertion: "",
      contextAfterAfterInsertion: nil)
    var visible = KeyboardProvisionalText(base: base, text: "明日の")
    func check(_ text: inout KeyboardProvisionalText, _ before: String?, after: String? = nil)
      -> Bool
    {
      text.isUntouched(
        currentDocument: document, contextBeforeInput: before, contextAfterInput: after)
    }
    #expect(check(&visible, "明日の"))
    // 送信などで入力欄が空になった
    #expect(!check(&visible, nil))
    // 差し替えの反映が遅れて前の文字が見えていても続け、差し替えた後に空になれば止める
    var replaced = visible.replacing(with: "明日の会議")
    #expect(check(&replaced, "明日の"))
    #expect(check(&replaced, "明日の会議"))
    #expect(!check(&replaced, nil))
    // 長い未確定の文字の途中からしか見えない
    var truncated = KeyboardProvisionalText(base: base, text: "明日の会議は10時です")
    #expect(check(&truncated, "会議は10時です"))
    #expect(!check(&truncated, "明日の会議"))
    var hidden = KeyboardProvisionalText(base: base, text: "明日の")
    #expect(check(&hidden, nil))
    #expect(!check(&hidden, nil, after: "明日の"))
    #expect(!check(&hidden, "別の文"))
    #expect(!String(reflecting: visible).contains("明日"))
  }

  @Test("iOS-13: 入れてよい文字は長くても全体を往復し、文字列表現には出さない")
  func liveCaptureKeepsWholeStreamedText() async throws {
    let text = String(repeating: "あ", count: StandbyLiveCapture.transcriptCapacity * 2)
    let live = StandbyLiveCapture(
      sessionID: SessionID(), levels: [], streamedText: text, provisionalText: text, updatedAt: now)
    try await signals.saveLiveCapture(live)
    #expect(try await signals.loadLiveCapture() == live)
    #expect(!String(reflecting: live).contains("あ"))
  }
}
