import Foundation
import UtterCore
import UtterPersistence

/// 待機セッションの録音を、本体アプリの録音セッション（`RecordingSessionModel`）で行う（iOS-04, #247）。
///
/// 録音 → 音声認識 → 整形 → 共有結果の保存は、本体アプリで録音するときと同じ流れを使う。
/// 結果はキーボードが作ったセッションIDで保存し、キーボードはそのIDで結果を見つける。
///
/// 開始の合図を受けてから録音が始まるまでには、マイクの許可の確認などで待ちがある。開始と取り消しは届いた順に
/// 1つずつ行い、停止はそのセッションの開始が済むのを待ってから行う。別のセッションの開始の合図で前の録音を捨てる
/// とき（`StandbySessionMachine` は取り消し→開始の順に求める）に、取り消しより先に新しい開始が走って断られない
/// ようにするため。渡されたIDのセッションが進行中でなければ、止めない（別のセッションを止めない）。
///
/// 録音中の様子（音量と途中の文字）は、キーボードが波形と途中の文字を出せるよう `liveWriter` に書く
/// （待機の合図で始めた録音だけ）。書き込みが重なったら、待たせたもののうち最新だけを書く。
/// 録音を止めた・捨てたら消し、途中の文字を App Group に残さない。
@MainActor
public final class RecordingStandbyCapture: StandbyCapturing {
  /// 録音中の様子への、次の書き込み
  private enum LiveWrite {
    case save(StandbyLiveCapture)
    case clear
  }

  private let model: RecordingSessionModel
  private let liveWriter: (any StandbyLiveCaptureWriting)?
  private let streamsDictation: @MainActor () -> Bool
  private let date: @Sendable () -> Date
  /// 待機の合図で始めた（まだ止めても捨ててもいない）セッション。この録音の様子だけを書く
  private var capturing: Set<SessionID> = []
  /// 次に行う書き込み。後から来たものが前のものを置き換える（消すは書くより後に来れば必ず残る）
  private var pendingLiveWrite: LiveWrite?
  /// 録音中の様子を書いている途中か
  private var isWritingLive = false
  /// 開始の途中の録音。停止の前に、開始が済むのを待つ
  private var starting: [SessionID: Task<Void, Never>] = [:]
  /// 直前に受けた開始・取り消し。次の開始・取り消しはこれが済んでから行う
  private var lastOperation: Task<Void, Never>?
  /// 取り消しを受けたセッション。開始の順番が来ても録音を始めない（iOS-06）。取り消しを終えたら外す
  private var abandoned: Set<SessionID> = []
  /// 今 `startRecording` の中にいる（マイクの許可の確認などを待っている）セッション
  private var startingNow: SessionID?

  /// - Parameters:
  ///   - liveWriter: 録音中の様子の書き込み先（App Group）。`nil` なら書かない
  ///   - streamsDictation: 音声入力を話しながら入れるか（iOS-13）。録音を始めるときに読み、その録音の間は変えない
  ///   - date: 書いた時刻。テストでは固定できる
  public init(
    model: RecordingSessionModel, liveWriter: (any StandbyLiveCaptureWriting)? = nil,
    streamsDictation: @escaping @MainActor () -> Bool = { false },
    date: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.model = model
    self.liveWriter = liveWriter
    self.streamsDictation = streamsDictation
    self.date = date
    guard liveWriter != nil else { return }
    model.onLiveCaptureChanged = { [weak self] sessionID in
      self?.publishLiveCapture(for: sessionID)
    }
  }

  /// 待機の合図で始めた録音の様子を書く
  private func publishLiveCapture(for sessionID: SessionID) {
    guard capturing.contains(sessionID) else { return }
    // 録音中に Claude で整形できた部分は整形後の表記で出す
    let transcript = model.liveTranscript
    enqueueLiveWrite(
      .save(
        StandbyLiveCapture(
          sessionID: sessionID, levels: model.levels.levels, transcript: transcript,
          streamedText: model.streamedText, provisionalText: model.streamedProvisionalText,
          updatedAt: date())))
  }

  /// 録音を止めた・捨てたときに、録音中の様子を消す
  private func clearLiveCapture() {
    guard liveWriter != nil else { return }
    enqueueLiveWrite(.clear)
  }

  /// 書き込みを順に行う。前の書き込みの途中なら、終わってから最新のものだけを行う
  private func enqueueLiveWrite(_ write: LiveWrite) {
    guard let liveWriter else { return }
    pendingLiveWrite = write
    guard !isWritingLive else { return }
    isWritingLive = true
    Task { [weak self] in
      while let write = self?.pendingLiveWrite {
        self?.pendingLiveWrite = nil
        // 書けなくても（端末のロック中など）録音は続ける。キーボードは古いものを出さない
        switch write {
        case .save(let live): try? await liveWriter.saveLiveCapture(live)
        case .clear: try? await liveWriter.clearLiveCapture()
        }
      }
      self?.isWritingLive = false
    }
  }

  /// キーボードが作ったIDで、音声入力の録音を始める
  public func beginCapture(_ sessionID: SessionID) {
    beginCapture(sessionID, purpose: .dictation)
  }

  /// キーボードが作ったIDで録音を始める。声で直すときは、認識した内容を `target` の結果の直し方の指示として扱う
  public func beginCapture(_ sessionID: SessionID, purpose: StandbyPurpose) {
    let revisionTarget: SessionID? =
      if case .revision(let target) = purpose { target } else { nil }
    let composing = purpose == .compose
    let streaming = purpose == .dictation && streamsDictation()
    capturing.insert(sessionID)
    let model = model
    let previous = lastOperation
    let start = Task { [weak self] in
      await previous?.value
      // 開始の順番を待つ間に取り消されていたら、キーボードが閉じた後にマイクを開かない
      guard let self, !abandoned.contains(sessionID) else { return }
      startingNow = sessionID
      await model.startRecording(
        sessionID: sessionID, revising: revisionTarget, composing: composing,
        streaming: streaming)
      if startingNow == sessionID { startingNow = nil }
    }
    starting[sessionID] = start
    lastOperation = start
  }

  /// 録音を止め、認識・整形・共有結果への保存が終わるまで待つ
  /// - Returns: 保存できたら `nil`。認識できる発話がなければ `noSpeech`、それ以外の失敗は `processingFailed`
  public func finishCapture(_ sessionID: SessionID) async -> StandbyFailure? {
    capturing.remove(sessionID)
    clearLiveCapture()
    await starting.removeValue(forKey: sessionID)?.value
    if model.activeSessionID == sessionID {
      model.stopRecording()
    }
    switch await model.outcome(of: sessionID) {
    case .saved: return nil
    case .failed(.noSpeech): return .noSpeech
    case .failed(.refinementFailed(let notice)):
      return notice.isConfigurationIssue ? .refinementNotConfigured : .refinementFailed
    case .failed(.revisionFailed(let notice)):
      return notice.isConfigurationIssue ? .refinementNotConfigured : .revisionFailed
    case .failed(.revisionTargetMissing): return .revisionTargetMissing
    case .failed, .cancelled: return .processingFailed
    }
  }

  /// 結果を入力履歴へ保存するのを、キーボードが挿入するか「入っていた」を選ぶまで待たせる（iAC-21）
  public func holdHistoryUntilInserted(_ sessionID: SessionID) {
    model.holdHistoryUntilInserted(sessionID)
  }

  /// 録音を止めて捨てる。認識の結果も保存しない（iOS-06）。
  ///
  /// そのセッションをもう録音している、または開始の途中なら、戻る前に止める（呼んだ側が続けて待機のオーディオを
  /// 作り直しても、録音を続けたままにしない, #248）。開始の順番を待っているだけなら、順番が来ても録音を始めない
  /// - Note: 共有結果への保存を始めた後は取り消せない（`RecordingSessionModel.cancel()` と同じ）
  public func abandonCapture(_ sessionID: SessionID) {
    capturing.remove(sessionID)
    clearLiveCapture()
    starting[sessionID] = nil
    abandoned.insert(sessionID)
    // 開始の途中（マイクの許可の確認中など）なら、すぐに取り消しを伝え、許可が返っても録音を始めないようにする。
    // 録音中なら、ここで止める（順番待ちの後に回さない）
    if startingNow == sessionID || model.activeSessionID == sessionID { model.cancel() }
    let model = model
    let previous = lastOperation
    lastOperation = Task { [weak self] in
      // このセッションの開始も、これより前に受けた操作に含まれる
      await previous?.value
      self?.abandoned.remove(sessionID)
      guard model.activeSessionID == sessionID else { return }
      model.cancel()
    }
  }
}
