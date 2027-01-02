import Foundation
import Observation
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

/// 本体アプリの録音セッションの進行（iOS-04, iOS-07, iOS-PERF-03）。
///
/// 録音 → 音声認識 → 整形 → 共有結果の保存を `SessionStateMachine` に沿って進め、
/// 画面に出す状態・通知・救済用の結果一覧を持つ。iOS では状態機械の `inserting` を「共有結果の保存」に使う。
/// - 録音は `AudioRecorder`、認識は `SpeechRecognizer`、ローカル整形は `LocalRefiner` を注入する。
///   クラウド整形は `CloudRefinement` を渡したときだけ使い、同意・API キー・予算がそろわなければローカル整形だけを使う（iOS-10）
/// - 割り込みは `handle(_:)` で受け、`RecordingInterruptionPolicy` に従って止める。止めたときも取得済みの音声は処理する
/// - 時刻・待ち時間・セッションIDは注入でき、テストでは実時間を待たない
/// - 録音中にキーボードへ書き出す様子（音量の履歴・途中の文字）と、保存した結果の文体・整形先を持つ（#201）。
///   音量は値だけを持ち、音声は持たない。途中の文字と結果の本文はログには記録しない
/// - 入力履歴（iOS-HIST-02）は、結果を確保した時点（共有結果に保存した・整形できず認識したままの文を画面に残した）に
///   `InputHistoryRecording` へ渡す。取り消した・捨てた録音、声で直す・手で直す書き換えは渡さない
@MainActor
@Observable
public final class RecordingSessionModel {
  /// セッションの終わり方（待機セッションが、停止の合図の後に結果を待つため, iOS-04）
  public enum SessionOutcome: Hashable, Sendable {
    /// 共有結果に保存した
    case saved
    /// 失敗した。理由が分かれば添える
    case failed(RecordingFailure?)
    /// 取り消した
    case cancelled
  }

  /// 現在の状態
  public private(set) var phase: SessionPhase = .idle
  /// 直近のセッションで録音を自動で止めた理由
  public private(set) var stopNotice: RecordingStopNotice?
  /// 直近のセッションを完了できなかった理由
  public private(set) var failure: RecordingFailure?
  /// 保存できなかった結果の本文。次の録音を始めるまで、この画面でコピーできる
  public private(set) var unsavedText: String?
  /// 救済画面に出す保存済みの結果（iOS-07）
  public private(set) var rescueList = SharedResultRescueList(items: [], unavailableCount: 0)
  /// 保存済みの結果を読み込めなかった（端末のロック中など）
  public private(set) var isRescueListUnavailable = false
  /// 直近のコピー操作の結果
  public private(set) var copyNotice: ResultCopyNotice?
  /// 直近のセッションで、クラウド整形を使えずローカル整形の結果を保存した理由（4.1節）
  public private(set) var refinementNotice: RefinementNotice?
  /// 直近の「この文章を消す」の結果
  public private(set) var discardNotice: ResultDiscardNotice?
  /// 次に録音するセッションの文体（整形モード, TXT-01）。録音を始めたときの値をそのセッションに使う
  public var refinementMode: RefinementMode
  /// 直近（進行中を含む）のセッションの文体。まだ録音していなければ `nil`
  public private(set) var sessionRefinementMode: RefinementMode?
  /// 録音中の途中の文字（確定済みと聞き取り中）。STT が途中経過を返す場合だけ埋まる。録音を始めるたびに空にする
  public private(set) var transcript = TranscriptPreview()
  /// 録音中の音量の波形。録音を始めるたびに空にする
  public private(set) var levels = AudioLevelHistory()
  /// 録音中のセッションの波形（`levels`）か途中の文字（`transcript`）が変わったときに呼ぶ
  /// （待機セッションでキーボードへ渡すため, iOS-04）。値は呼ばれた側がこのモデルから読む。音声は渡さない
  @ObservationIgnored public var onLiveCaptureChanged: (@MainActor (SessionID) -> Void)?
  /// 保存した結果の文体と整形先。このアプリを起動してから保存した結果だけを持つ（本文は持たない）
  public private(set) var resultContexts: [SessionID: SavedResultContext] = [:]

  @ObservationIgnored private var stateMachine: SessionStateMachine
  /// 直す画面で読み込んだ結果の種類。直している間に元の結果が消えても、直した結果を自動で入れてよいかを種類で決める
  @ObservationIgnored private var editingKinds: [SessionID: SharedResultKind] = [:]
  @ObservationIgnored private var capture: Capture?
  /// 進行中のセッションが声で直す結果。音声入力なら `nil`
  @ObservationIgnored private var revisionTarget: SessionID?
  /// Compose（iOS-11）の録音か。話した内容を何を書くかの指示として扱う
  @ObservationIgnored private var composing = false
  /// 話しながら入れる録音か（iOS-13）
  @ObservationIgnored private var streams = false
  /// 話しながら入れる文字。最初に確定した部分を受け取ったときに辞書を読んで作る
  @ObservationIgnored private var streamed: StreamedDictation?
  /// 話しながら入れる録音で、入力欄に入れてよい文字の全体。ほかの録音では `nil`
  public var streamedText: String? { streams ? streamed?.text ?? "" : nil }
  /// 話しながら入れる録音で、`streamedText` の後ろに続く、まだ変わりうる部分。ほかの録音では `nil`
  public var streamedProvisionalText: String? { streams ? streamedProvisional : nil }
  @ObservationIgnored private var streamedProvisional = ""
  /// 録音中の途中の文字を Claude で整形して表示に使うか（iOS-04）。整形は表示のためだけで、保存する結果は止めた後の整形で作る
  @ObservationIgnored public var refinesLiveTranscript = false
  /// 録音中に整形した途中の文字。`source` は整形に送った途中の文字
  @ObservationIgnored private var liveRefinement: (source: String, refined: String)?
  /// 最後に途中の文字の整形へ送った文字数（整形に失敗しても同じ入力を送り直さないよう、送り始めたときに更新する）
  @ObservationIgnored private var liveRefineSentCount = 0
  /// 録音中の途中の文字の整形（同時に1件まで）
  @ObservationIgnored private var liveRefineTask: Task<Void, Never>?
  /// 最後に途中の文字の整形を始めた時刻
  @ObservationIgnored private var lastLiveRefineAt: ContinuousClock.Instant?
  /// 止めた後の整形が、途中の文字の整形の完了を待ち始めた・待ち終えたときに呼ぶ（テストで順序を確かめるため）
  @ObservationIgnored var onLiveRefinementWait: (@MainActor (LiveRefinementWait) -> Void)?
  enum LiveRefinementWait: Hashable, Sendable {
    case began
    case ended
  }
  /// 途中の文字の整形を始める最短の間隔と、前に送った文字から増えた最小の文字数（送りすぎない）
  static let liveRefineInterval: Duration = .milliseconds(1500)
  static let liveRefineMinimumGrowth = 4
  @ObservationIgnored private var isPreparing = false
  /// 準備中（マイクの許可の確認中など）に取り消されたか。許可が返っても録音を始めない
  @ObservationIgnored private var cancelledWhilePreparing = false
  /// 一覧の読み直しの世代。後から始めた読み直しの結果だけを反映する
  @ObservationIgnored private var refreshGeneration = 0
  /// 入力履歴への保存を、挿入か「入っていた」まで待つセッション（「閉じても録音を続ける」で離れた録音, iAC-21）
  @ObservationIgnored private var historyWaitsForInsertion: Set<SessionID> = []
  @ObservationIgnored private let dependencies: Dependencies

  private typealias OutcomeWaiter = CheckedContinuation<SessionOutcome, Never>
  /// セッションの終わりを待っているもの
  @ObservationIgnored private var outcomeWaiters: [SessionID: [OutcomeWaiter]] = [:]
  /// 直近に終わったセッションの終わり方（待ち始める前に終わっていた場合に返す）
  @ObservationIgnored private var lastOutcome: (sessionID: SessionID, outcome: SessionOutcome)?

  /// 進行中のセッションの録音と認識
  private struct Capture {
    let sessionID: SessionID
    let audio: BoundedAudioStream
    var recognition: Task<Void, Never>?
    var deadline: Task<Void, Never>?
  }

  private struct Dependencies {
    let recorder: any AudioRecorder
    let recognizer: any SpeechRecognizer
    let refiner: any LocalRefiner
    /// 記号の名前を記号にする変換の設定（TXT-05, #289）。整形のたびに読む
    let spokenSymbols: () -> SpokenSymbolSettings
    /// 辞書（TXT-03, #298）。整形のたびにメインスレッドの外で読む。読めなければ `nil`
    let dictionary: @Sendable () async -> UserDictionary?
    /// 整形のカスタム指示（#298）。整形のたびに読む
    let customInstruction: () -> String?
    let cloudRefinement: CloudRefinement?
    let cloudRevision: CloudRevision?
    let cloudCompose: CloudCompose?
    let store: SharedResultStore
    let rescue: SharedResultRescueCoordinator
    /// 「この文章を消す」に使う。本体アプリは挿入しない
    let insertion: SharedResultInsertionCoordinator
    let copier: any SharedResultTextCopier
    let policy: RecordingInterruptionPolicy
    let audioBuffer: AudioStreamBuffer
    let resultConfiguration: SharedResultConfiguration
    let now: @Sendable () -> ContinuousClock.Instant
    let sleep: @Sendable (Duration) async throws -> Void
    let date: @Sendable () -> Date
    /// 使用量と費用の統計の記録の口（AI-08）
    let usage: (any UsageEventRecording)?
    /// 入力履歴の記録の口（iOS-HIST-02）
    let history: (any InputHistoryRecording)?
  }

  /// - Parameters:
  ///   - recorder: 録音の実装
  ///   - recognizer: 音声認識。STT エンジンの判定（#54）までは `UnconfiguredSpeechRecognizer`
  ///   - refiner: ローカル整形。既定は Local Basic（AI-03）。クラウド整形の退避先にも使う
  ///   - spokenSymbols: 記号の名前を記号にする変換の設定（TXT-05, #289）。整形のたびに呼び、保存した設定の変更を次の整形から使う。
  ///     既定はすべてオン
  ///   - dictionary: 辞書（TXT-03, #298）。整形のたびにメインスレッドの外で読む。既定は辞書なし
  ///   - customInstruction: 整形のカスタム指示（#298）。整形のたびに読む。既定はなし
  ///   - cloudRefinement: クラウド整形。`nil` ならローカル整形だけを使う
  ///   - cloudRevision: 挿入前の結果を声で直す書き換え（iOS-04）。`nil` なら直せない
  ///   - cloudCompose: Compose の文章作成（iOS-11）。`nil` なら作れない（指示だけを残す）
  ///   - refinementMode: 最初の整形モード（文体）。既定は Natural。後から `refinementMode` で変えられる
  ///   - storage: 共有結果の保存先
  ///   - copier: 救済画面のコピー先（クリップボード）
  ///   - policy: 割り込みへの対応方針
  ///   - sessionConfiguration: 最大録音時間など
  ///   - audioBuffer: 音声バッファの上限（REC-05）
  ///   - resultConfiguration: 共有結果の有効期限など
  ///   - makeSessionID: セッションIDの生成
  ///   - now: 単調増加の現在時刻（最大録音時間の判定）
  ///   - sleep: 最大録音時間まで待つ実装
  ///   - date: 実時刻（共有結果の作成時刻・期限の判定）
  ///   - usage: 使用量と費用の統計の記録の口（AI-08）。結果を保存した音声入力ごとに、録音の時間と保存した文字数を記録する。
  ///     声で直す書き換え（iOS-04）は `CloudRevision` が Edit として記録するため、ここでは記録しない（二重に数えない）。
  ///     本文は記録しない。`nil` なら記録しない
  ///   - history: 入力履歴の記録の口（iOS-HIST-02）。結果を確保したときに、整形後の文と認識したままの文を渡す。`nil` なら渡さない
  public init(
    recorder: any AudioRecorder,
    recognizer: any SpeechRecognizer,
    refiner: any LocalRefiner = LocalBasicRefiner(),
    spokenSymbols: @escaping () -> SpokenSymbolSettings = { SpokenSymbolSettings() },
    dictionary: @escaping @Sendable () async -> UserDictionary? = { nil },
    customInstruction: @escaping () -> String? = { nil },
    cloudRefinement: CloudRefinement? = nil,
    cloudRevision: CloudRevision? = nil,
    cloudCompose: CloudCompose? = nil,
    refinementMode: RefinementMode = .natural,
    storage: SharedResultStorage,
    copier: any SharedResultTextCopier,
    policy: RecordingInterruptionPolicy = RecordingInterruptionPolicy(),
    sessionConfiguration: SessionConfiguration = SessionConfiguration(),
    audioBuffer: AudioStreamBuffer = AudioStreamBuffer(),
    resultConfiguration: SharedResultConfiguration = SharedResultConfiguration(),
    makeSessionID: @escaping @Sendable () -> SessionID = { SessionID() },
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    date: @escaping @Sendable () -> Date = { Date() },
    usage: (any UsageEventRecording)? = nil,
    history: (any InputHistoryRecording)? = nil
  ) {
    self.refinementMode = refinementMode
    stateMachine = SessionStateMachine(
      configuration: sessionConfiguration, makeSessionID: makeSessionID)
    dependencies = Dependencies(
      recorder: recorder, recognizer: recognizer, refiner: refiner, spokenSymbols: spokenSymbols,
      dictionary: dictionary, customInstruction: customInstruction,
      cloudRefinement: cloudRefinement, cloudRevision: cloudRevision, cloudCompose: cloudCompose,
      store: storage.store,
      rescue: SharedResultRescueCoordinator(store: storage.store, copier: copier, now: date),
      insertion: SharedResultInsertionCoordinator(
        store: storage.store, inserter: MainAppDoesNotInsert(), now: date),
      copier: copier, policy: policy, audioBuffer: audioBuffer,
      resultConfiguration: resultConfiguration, now: now, sleep: sleep, date: date, usage: usage,
      history: history)
  }

  /// 録音中か（画面の自動ロックを止めるかの判断に使う）
  public var isRecording: Bool { phase == .recording }

  /// 進行中（失敗の表示中を含む）のセッションのID。なければ `nil`
  public var activeSessionID: SessionID? { stateMachine.activeSession?.id }

  /// 新しい録音を始められるか（待機中か、失敗の表示中）
  /// 待機を始めてよいか。録音の準備中（マイクの許可の確認待ち）も録音中と同じく始めない（#267）
  public var canStartStandby: Bool {
    canStartRecording && !isPreparing
  }

  public var canStartRecording: Bool {
    switch phase {
    case .idle, .error: true
    case .recording, .recognizing, .refining, .inserting: false
    }
  }

  /// 開始・停止の操作（REC-06）。待機中なら録音を始め、録音中なら止める。
  public func toggleRecording() async {
    if phase == .recording {
      stopRecording()
    } else {
      await startRecording()
    }
  }

  /// 録音を始める。失敗の表示中なら閉じてから始める。処理中は何もしない。
  /// - Parameter sessionID: セッションのID。`nil` なら作る。待機セッションでは、キーボードが作った ID を渡し、
  ///   その ID で共有結果を保存する（キーボードが結果を見つけるため, iOS-04）
  ///   - revising: 挿入前の結果を声で直すときの対象。話した内容を直し方の指示として扱い、対象を書き換えた結果を
  ///     `sessionID` で保存し、対象は消す（iOS-04）。`nil` なら音声入力
  ///   - composing: Compose（iOS-11）の録音か。話した内容を何を書くかの指示として扱う
  ///   - streaming: 話しながら入れる録音か（iOS-13）。確定した部分から順に `streamedText` に足し、Claude では整形しない。
  ///     声で直す・Compose では使わない
  public func startRecording(
    sessionID requested: SessionID? = nil, revising: SessionID? = nil, composing: Bool = false,
    streaming: Bool = false
  ) async {
    guard !isPreparing else { return }
    if case .error = stateMachine.phase {
      dismissError()
    }
    guard stateMachine.phase == .idle else { return }
    isPreparing = true
    cancelledWhilePreparing = false
    defer { isPreparing = false }
    stopNotice = nil
    failure = nil
    copyNotice = nil
    discardNotice = nil
    refinementNotice = nil

    guard await dependencies.recorder.requestPermission() else {
      failure = .microphoneDenied
      return
    }
    // 許可の確認を待つ間に取り消されたら、録音を始めない（キーボードが閉じた後にマイクを開かない, iOS-06）
    guard !cancelledWhilePreparing else { return }
    let start = stateMachine.start(at: dependencies.now(), sessionID: requested)
    guard case .started(let token) = start else { return }
    let sessionID = token.sessionID
    revisionTarget = revising
    self.composing = revising == nil && composing
    streams = streaming && revising == nil && !composing
    streamed = nil
    streamedProvisional = ""
    liveRefineTask?.cancel()
    liveRefineTask = nil
    liveRefinement = nil
    liveRefineSentCount = 0
    lastLiveRefineAt = nil
    sessionRefinementMode = refinementMode
    transcript = TranscriptPreview()
    levels = AudioLevelHistory()
    let (audio, chunks) = BoundedAudioStream.make(buffer: dependencies.audioBuffer)
    do {
      try dependencies.recorder.start(
        onChunk: { [weak self] chunk in
          // 波形には音量の値だけを渡し、音声は渡さない
          let level = AudioLevelHistory.level(of: chunk.samples)
          if case .limitReached = audio.yield(chunk) {
            Task { @MainActor in self?.bufferLimitReached(sessionID) }
          }
          Task { @MainActor in self?.receiveLevel(level, for: sessionID) }
        },
        onFailure: { [weak self] in
          Task { @MainActor in self?.recorderFailed(sessionID) }
        })
    } catch {
      audio.finish()
      dependencies.recorder.stop()
      failure = .recordingUnavailable
      apply(.failed, token: token)
      return
    }

    var capture = Capture(sessionID: sessionID, audio: audio)
    let events = dependencies.recognizer.recognize(chunks, session: sessionID)
    capture.recognition = Task { [weak self] in
      for await event in events {
        guard let self else { return }
        await self.receive(event)
        if event.kind.isTerminal { return }
      }
    }
    capture.deadline = Task { [weak self] in
      await self?.watchDeadline(sessionID)
    }
    self.capture = capture
    // 保存できなかった本文は、新しい録音を始められたときにだけ消す（始められなければまだコピーできる）
    unsavedText = nil
    phase = stateMachine.phase
  }

  /// 利用者の操作で録音を止め、認識へ進む。録音中でなければ何もしない。
  public func stopRecording() {
    guard stateMachine.stopRecording(at: dependencies.now()) != nil else { return }
    if stateMachine.activeSession?.stopReason == .maxDurationReached {
      stopNotice = .maxDurationReached
    }
    endCapture(cancelsRecognition: false)
    phase = stateMachine.phase
  }

  /// セッションが終わるまで待ち、終わり方を返す（待機セッションの停止の後, iOS-04）。
  ///
  /// 既に終わっていれば、すぐに返す。進行中でも直近に終わったものでもない ID（始められなかったなど）は、
  /// 失敗として返す
  public func outcome(of sessionID: SessionID) async -> SessionOutcome {
    if let lastOutcome, lastOutcome.sessionID == sessionID {
      return lastOutcome.outcome
    }
    guard stateMachine.activeSession?.id == sessionID else {
      return .failed(failure)
    }
    return await withCheckedContinuation { continuation in
      outcomeWaiters[sessionID, default: []].append(continuation)
    }
  }

  /// このセッションの結果を入力履歴へ保存するのを、キーボードが挿入するか「入っていた」を選ぶまで待たせる（iAC-21）。
  ///
  /// 「閉じても録音を続ける」でキーボードが離れた待機セッションの録音に、止める前に呼ぶ。
  /// 整形できず共有結果に保存しなかった結果は、挿入できないため履歴に残さない
  public func holdHistoryUntilInserted(_ sessionID: SessionID) {
    historyWaitsForInsertion.insert(sessionID)
    dependencies.history?.prepareToWaitForInsertion(sessionID)
  }

  /// 録音〜整形中のセッションを破棄する（REC-01）。保存中は取り消せないため何もしない。
  public func cancel() {
    // 準備中は状態機械がまだ録音していないため、準備が済んでも録音を始めないよう覚えておく
    if isPreparing { cancelledWhilePreparing = true }
    guard let cancelled = stateMachine.cancel() else { return }
    finish(cancelled, .cancelled)
    endCapture(cancelsRecognition: true)
    capture = nil
    stopNotice = nil
    phase = stateMachine.phase
  }

  /// 失敗の表示を閉じる。保存できなかった本文は次の録音まで残す。
  public func dismissError() {
    if stateMachine.dismissError() {
      endCapture(cancelsRecognition: true)
      capture = nil
    }
    failure = nil
    phase = stateMachine.phase
  }

  /// OS の通知を割り込みとして処理する（iOS-PERF-03）。
  public func handle(_ signal: RecordingSystemSignal) {
    handleInterruption(signal.recordingInterruption)
  }

  /// 割り込みを `RecordingInterruptionPolicy` に従って処理する。録音中でなければ何もしない。
  public func handleInterruption(_ interruption: RecordingInterruption) {
    guard let capture else { return }
    let outcome = stateMachine.handleInterruption(
      interruption, capturedAudioDuration: capturedDuration(capture.audio),
      policy: dependencies.policy)
    switch outcome {
    case .continued, .ignored:
      return
    case .stopped:
      if case .interrupted(let cause) = stateMachine.activeSession?.stopReason {
        stopNotice = .interrupted(cause)
      }
      endCapture(cancelsRecognition: false)
    case .aborted(let cause):
      failure = .interruptedWithoutAudio(cause)
      endCapture(cancelsRecognition: true)
      self.capture = nil
      finish(capture.sessionID, .failed(failure))
    }
    phase = stateMachine.phase
  }

  // MARK: 救済導線（iOS-07）

  /// 起動時・前面に戻ったときに呼ぶ。期限切れ・挿入済みの結果を削除し、中断された挿入を復旧してから一覧を読み直す
  /// （iOS-IPC-05, iOS-IPC-06）。
  public func prepareResults() async {
    // 挿入を待っていた履歴を、整理で共有結果が消える前に片付ける（控えのない挿入済みは少し待ってから捨てる）
    await dependencies.history?.settle()
    _ = try? await dependencies.store.cleanUp(at: dependencies.date())
    await refreshResults()
  }

  /// 保存済みの結果の一覧を読み直す。
  public func refreshResults() async {
    refreshGeneration += 1
    let generation = refreshGeneration
    let loaded: SharedResultRescueList
    do {
      loaded = try await dependencies.rescue.items()
    } catch {
      guard generation == refreshGeneration else { return }
      rescueList = SharedResultRescueList(items: [], unavailableCount: 0)
      isRescueListUnavailable = true
      return
    }
    // 起動時・前面への復帰・保存後・コピー後の読み直しが重なっても、古い一覧で上書きしない
    guard generation == refreshGeneration else { return }
    rescueList = loaded
    isRescueListUnavailable = false
    // 一覧から消えた結果（期限切れ・挿入済み・消した結果）の文体と整形先は持ち続けない
    let sessionIDs = Set(loaded.items.map(\.sessionID))
    resultContexts = resultContexts.filter { sessionIDs.contains($0.key) }
  }

  /// 保存済みの結果をクリップボードへコピーする。コピーした結果はキーボードからは挿入できなくなる。
  public func copyResult(_ sessionID: SessionID) async {
    do {
      copyNotice =
        switch try await dependencies.rescue.copy(sessionID: sessionID) {
        case .copied: .copied
        case .conflicted, .notCopied, .notFound: .notCopied
        }
    } catch {
      copyNotice = .failed
    }
    await refreshResults()
  }

  /// 保存できなかった結果の本文をクリップボードへコピーする。
  public func copyUnsavedText() async {
    guard let unsavedText else { return }
    await dependencies.copier.copy(unsavedText)
    copyNotice = .copied
  }

  /// 利用者の「この文章を消す」操作を受けて、保存済みの結果を消す（iOS-IPC-01〜03, iOS-IPC-05）。
  ///
  /// キーボードの「消す」と同じく挿入済みとして記録してから削除するため、キーボードからも入れられなくなる。
  /// キーボードが挿入中（猶予時間内）の結果は消さない。
  /// - Returns: 消した（すでになかった場合を含む）か
  @discardableResult
  public func discardResult(_ sessionID: SessionID) async -> Bool {
    copyNotice = nil
    let notice: ResultDiscardNotice
    do {
      notice =
        switch try await dependencies.insertion.discard(sessionID: sessionID) {
        case .dismissed, .notFound: .discarded
        case .notDismissed: .inserting
        case .conflicted: .conflicted
        }
    } catch {
      notice = .failed
    }
    discardNotice = notice
    if notice == .discarded {
      resultContexts[sessionID] = nil
    }
    await refreshResults()
    return notice == .discarded
  }

  /// 手で直す結果の本文（iOS-05）。挿入を待っている結果だけを返し、それ以外（挿入済み・挿入中・消した・
  /// 見つからない・読めない）は `nil`。本文は画面に出すだけで、保存・記録しない
  public func editableText(of sessionID: SessionID) async -> String? {
    guard let result = try? await dependencies.store.load(sessionID: sessionID),
      result.status == .ready, result.expiresAt > dependencies.date()
    else {
      return nil
    }
    editingKinds[sessionID] = result.kind
    return result.text
  }

  /// 手で直した本文で、挿入前の結果を置き換える（iOS-05）。
  ///
  /// 直した本文を新しいセッションの結果として保存してから、直す前の結果が挿入を待っていれば消す。
  /// キーボードは新しいほうを挿入候補にする。直している間に直す前の結果がなくなっていても（キーボードで消した・
  /// 挿入した）、直した本文は保存して挿入できるようにする。直す前の結果がどうなっていたかを返し、呼ぶ側はそれを見て
  /// 元のアプリに戻ったときに自動で入れてもらうかを決める（`ResultReplacement.allowsAutomaticInsertion`）。
  /// - Returns: 保存した結果と、直す前の結果の状態。本文が空・保存できなければ `nil`
  @discardableResult
  public func replaceResult(_ sessionID: SessionID, with text: String) async -> ResultReplacement? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let replacement = SessionID()
    // 直す前の結果の種類（Compose の下書き・指示だけ）を引き継ぐ。下書きを直しても自動では入れない（iOS-11）。
    // 元の結果が読めなければ、直す画面で読み込んだときの種類を使う。それもわからなければ自動では入れない
    let loadedKind = ((try? await dependencies.store.load(sessionID: sessionID)) ?? nil)?.kind
    let kind = loadedKind ?? editingKinds[sessionID]
    editingKinds[sessionID] = nil
    do {
      try await dependencies.store.save(
        SharedResult(
          sessionID: replacement, text: trimmed, createdAt: dependencies.date(),
          configuration: dependencies.resultConfiguration, kind: kind ?? .refined),
        expectedRevision: nil)
    } catch {
      return nil
    }
    // 挿入を待っている履歴は、直した結果の挿入を元の発話の挿入として受け付ける
    dependencies.history?.resultReplaced(sessionID, by: replacement)
    let original = await retireOriginal(sessionID)
    resultContexts[replacement] = resultContexts.removeValue(forKey: sessionID)
    await refreshResults()
    return ResultReplacement(sessionID: replacement, original: original, kind: kind)
  }

  /// 直す前の結果が挿入を待っていれば消し、直す前の結果がどうなっていたかを返す。
  /// 消せなくても、直した結果のほうが新しいためキーボードはそちらを出す
  private func retireOriginal(_ sessionID: SessionID) async -> ResultReplacement.Original {
    let loaded: SharedResult?
    do {
      loaded = try await dependencies.store.load(sessionID: sessionID)
    } catch {
      return .unknown
    }
    guard let loaded else { return .notFound }
    switch loaded.insertability(for: sessionID, at: dependencies.date()) {
    case .consumed:
      return .consumed
    case .inProgress:
      return .inserting
    case .needsConfirmation:
      return .needsConfirmation
    case .insertable, .expired, .invalidTimestamp, .sessionMismatch:
      break
    }
    // 読んだ後にキーボードが挿入を始めていれば消さず、その状態を返す
    do {
      switch try await dependencies.insertion.discard(sessionID: sessionID) {
      case .dismissed: return .waiting
      case .notFound: return .notFound
      case .notDismissed(.consumed): return .consumed
      case .notDismissed(.inProgress): return .inserting
      case .notDismissed(.needsConfirmation): return .needsConfirmation
      case .notDismissed, .conflicted: return .unknown
      }
    } catch {
      return .unknown
    }
  }

  // MARK: 録音の終了と認識の結果

  private func capturedDuration(_ audio: BoundedAudioStream) -> Duration {
    let sampleRate = dependencies.recorder.sampleRate
    guard sampleRate > 0 else { return .zero }
    // 受け入れたバイト数は PCM16 換算（1サンプル2バイト）
    return .seconds(Double(audio.byteCount / 2) / Double(sampleRate))
  }

  /// 録音を止め、音声のストリームを終える。`cancelsRecognition` なら認識も止める。何度呼んでもよい
  private func endCapture(cancelsRecognition: Bool) {
    guard let capture else { return }
    dependencies.recorder.stop()
    capture.audio.finish()
    capture.deadline?.cancel()
    if cancelsRecognition {
      capture.recognition?.cancel()
    }
  }

  private func watchDeadline(_ sessionID: SessionID) async {
    while capture?.sessionID == sessionID, let deadline = stateMachine.recordingDeadline {
      let remaining = dependencies.now().duration(to: deadline)
      do {
        try await dependencies.sleep(max(remaining, .zero))
      } catch {
        return
      }
      guard capture?.sessionID == sessionID else { return }
      if stateMachine.stopRecordingIfLimitReached(at: dependencies.now()) != nil {
        stopNotice = .maxDurationReached
        endCapture(cancelsRecognition: false)
        phase = stateMachine.phase
        return
      }
    }
  }

  /// 録音中のセッションの音量を波形に足す
  private func receiveLevel(_ level: Float, for sessionID: SessionID) {
    guard capture?.sessionID == sessionID, stateMachine.phase == .recording else { return }
    levels.append(level)
    onLiveCaptureChanged?(sessionID)
  }

  private func bufferLimitReached(_ sessionID: SessionID) {
    guard capture?.sessionID == sessionID,
      stateMachine.stopRecordingAtBufferLimit() != nil
    else { return }
    stopNotice = .bufferLimitReached
    endCapture(cancelsRecognition: false)
    phase = stateMachine.phase
  }

  /// 録音を続けられなくなった。録音エンジンを作り直す必要があるメディアサービスのリセットと同じに扱い、
  /// 取得済みの音声は処理する
  private func recorderFailed(_ sessionID: SessionID) {
    guard capture?.sessionID == sessionID else { return }
    handleInterruption(.mediaServicesReset)
  }

  private func receive(_ event: RecognitionEvent) async {
    guard capture?.sessionID == event.sessionID else { return }
    switch event.kind {
    case .partial, .confirmed:
      // 途中の文字は画面（待機セッションではキーボード）に出すだけで、保存・記録しない
      transcript.apply(event.kind)
      if streams {
        guard await prepareStreamedDictation(for: event.sessionID) else { return }
        if case .confirmed(let chunk) = event.kind { streamed?.append(confirmed: chunk) }
        streamedProvisional = streamed?.provisional(transcript.provisionalText) ?? ""
      }
      onLiveCaptureChanged?(event.sessionID)
      scheduleLiveRefinement(for: event.sessionID)
    case .completed(let text):
      finishRecordingEarly()
      guard stateMachine.phase == .recognizing, let token = stateMachine.currentToken else {
        return
      }
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        failure = .noSpeech
        apply(.failed, token: token)
        return
      }
      apply(.recognitionCompleted, token: token)
      await refineAndSave(text)
    case .failed(let error):
      finishRecordingEarly()
      guard stateMachine.phase == .recognizing, let token = stateMachine.currentToken else {
        return
      }
      failure = error == .modelUnavailable ? .recognizerUnavailable : .recognitionFailed
      apply(.failed, token: token)
    }
  }

  /// 話しながら入れる文字の処理に使う辞書などを、最初の1回だけ読む（iOS-13）
  /// - Returns: 続けてよければ `true`。読む間に取り消された・別の録音が始まったなら `false`
  private func prepareStreamedDictation(for sessionID: SessionID) async -> Bool {
    guard streamed == nil else { return true }
    let mode = sessionRefinementMode ?? refinementMode
    let dictionary = mode == .raw ? nil : await dependencies.dictionary()
    guard capture?.sessionID == sessionID else { return false }
    streamed = StreamedDictation(
      preparer: RefinementRequestPreparer(
        dictionary: dictionary, spokenSymbols: dependencies.spokenSymbols()),
      refiner: dependencies.refiner, mode: mode)
    return true
  }

  /// 認識が録音より先に終わった場合は、録音を止めて認識の段階へ進める（認識は終端イベントの後に音声を読まない）
  private func finishRecordingEarly() {
    guard stateMachine.phase == .recording else { return }
    stateMachine.stopRecording(at: dependencies.now())
    endCapture(cancelsRecognition: false)
  }

  /// 録音中の途中の文字。録音中に Claude で整形できた部分は整形後の表記にし、その後ろは整形前の文字をつなげる。
  /// 表示だけに使い、保存・挿入には使わない
  public var liveTranscript: String {
    let raw = transcript.confirmedText + transcript.provisionalText
    guard let liveRefinement, raw.hasPrefix(liveRefinement.source) else { return raw }
    return liveRefinement.refined + raw.dropFirst(liveRefinement.source.count)
  }

  /// 途中の文字が十分に増え、前の整形から間が空いていれば、途中の文字を Claude で整形する（表示のため, iOS-04）。
  /// 送るかどうか・同意・API キー・予算は止めた後の整形と同じ `CloudRefinement` が確かめる。Claude で整形できなければ表示を変えない
  private func scheduleLiveRefinement(for sessionID: SessionID) {
    guard refinesLiveTranscript, revisionTarget == nil, !composing, !streams,
      liveRefineTask == nil,
      let cloud = dependencies.cloudRefinement, capture?.sessionID == sessionID,
      stateMachine.phase == .recording
    else {
      return
    }
    let source = transcript.confirmedText + transcript.provisionalText
    guard source.count >= liveRefineSentCount + Self.liveRefineMinimumGrowth else { return }
    let now = dependencies.now()
    if let lastLiveRefineAt, lastLiveRefineAt.duration(to: now) < Self.liveRefineInterval { return }
    lastLiveRefineAt = now
    liveRefineSentCount = source.count
    // 途中の文字は表示のためだけで挿入には使わないため、辞書の読み込み（ディスク）を録音中に繰り返さない。
    // 置換・辞書語・カスタム指示は、止めた後の整形でだけ添える（#298）
    let request = RefinementRequest(text: source, mode: sessionRefinementMode ?? refinementMode)
    let refiner = dependencies.refiner
    liveRefineTask = Task { [weak self] in
      let result = try? await cloud.refine(request, localRefiner: refiner)
      // 次の録音の整形を消さないよう、同じセッションのときだけ外す
      guard let self, capture?.sessionID == sessionID else { return }
      liveRefineTask = nil
      guard !Task.isCancelled, stateMachine.phase == .recording else { return }
      if let result, result.route == .cloud {
        liveRefinement = (source, result.text)
        onLiveCaptureChanged?(sessionID)
      }
      // 整形を待つ間に増えた分も整形する
      scheduleLiveRefinement(for: sessionID)
    }
  }

  private func refineAndSave(_ text: String) async {
    guard stateMachine.phase == .refining, let refining = stateMachine.currentToken else { return }
    // 録音中の途中の文字の整形が残っていれば止めてから整形する（予算の予約が重ならないように）
    if let liveRefineTask {
      liveRefineTask.cancel()
      onLiveRefinementWait?(.began)
      await liveRefineTask.value
      // 待つ間に取り消され、別の録音が始まっていれば、この本文を使わない。
      // 次の録音の途中の文字の整形を消さないよう、外すのは同じ録音のままだと確かめてから
      let isSameSession = stateMachine.phase == .refining && stateMachine.currentToken == refining
      if isSameSession { self.liveRefineTask = nil }
      onLiveRefinementWait?(.ended)
      guard isSameSession else { return }
    }
    if let target = revisionTarget {
      await reviseAndSave(instruction: text, target: target, token: refining)
      return
    }
    if composing {
      await composeAndSave(instruction: text, token: refining)
      return
    }
    let mode = sessionRefinementMode ?? refinementMode
    if streams {
      // 入れた文字を変えないよう、全体を整形し直さず、残りだけを足して保存する。Claude には送らない（iOS-13）
      guard await prepareStreamedDictation(for: refining.sessionID),
        stateMachine.currentToken == refining, var streamed
      else { return }
      streamed.finish(completed: text, provisional: transcript.provisionalText)
      self.streamed = streamed
      await saveRefined(
        streamed.text, rawText: text, mode: mode,
        route: .localOnly(mode == .raw ? .rawMode : .cloudNotConfigured), token: refining)
      return
    }
    // 辞書の置換・辞書語（TXT-03, #298）、記号の名前の変換（TXT-05, #289）、カスタム指示（#298）を添える。Raw では変えない
    let dictionary = mode == .raw ? nil : await dependencies.dictionary()
    // 辞書を読む間に取り消されたセッションの結果は使わない
    guard stateMachine.currentToken == refining else { return }
    let request = RefinementRequestPreparer(
      dictionary: dictionary, spokenSymbols: dependencies.spokenSymbols(),
      customInstruction: dependencies.customInstruction()
    ).prepare(transcript: text, mode: mode)
    let refined: String
    let route: SessionRefinementRoute
    if let cloud = dependencies.cloudRefinement {
      let result: SessionRefinementResult
      do {
        result = try await cloud.refine(request, localRefiner: dependencies.refiner)
      } catch {
        // キャンセルした操作が状態を戻していなければ、整形中のまま残さず失敗として閉じる
        if stateMachine.currentToken == refining {
          apply(.failed, token: refining)
        }
        return
      }
      // 整形を待つ間にキャンセルされたセッションの結果は使わない
      guard stateMachine.currentToken == refining else { return }
      // 整形を Claude に限るなら、Claude で整形できなかった結果は入れない。認識した文はこの画面でだけコピーできる
      if cloud.requiresCloud, mode != .raw, result.route != .cloud {
        refinementNotice = nil
        unsavedText = text
        failure = .refinementFailed(
          RefinementNotice(route: result.route) ?? .configurationUnavailable)
        // 認識したままの文をこの画面に残したため、履歴にも認識したままの文だけを残す（iOS-HIST-02）。
        // 挿入を待つ録音は、挿入できる結果がないため残さない
        if !historyWaitsForInsertion.contains(refining.sessionID) {
          dependencies.history?.resultSecured(
            InputHistoryCandidate(
              sessionID: refining.sessionID, text: text, rawText: nil,
              refinementOutcome: .notRefined, securedAt: dependencies.date()),
            waitsForInsertion: false)
        }
        apply(.failed, token: refining)
        return
      }
      refined = result.text
      route = result.route
      refinementNotice = RefinementNotice(route: result.route)
    } else {
      refined = dependencies.refiner.refine(request)
      route = mode == .raw ? .localOnly(.rawMode) : .localOnly(.cloudNotConfigured)
    }
    await saveRefined(refined, rawText: text, mode: mode, route: route, token: refining)
  }

  /// 整形した本文を共有結果に保存し、履歴・統計へ渡してセッションを終える
  private func saveRefined(
    _ refined: String, rawText text: String, mode: RefinementMode, route: SessionRefinementRoute,
    token refining: SessionToken
  ) async {
    guard !refined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      failure = .noSpeech
      apply(.failed, token: refining)
      return
    }
    apply(.refinementCompleted, token: refining)
    guard let saving = stateMachine.currentToken else { return }
    let result = SharedResult(
      sessionID: saving.sessionID, text: refined, createdAt: dependencies.date(),
      configuration: dependencies.resultConfiguration)
    do {
      try await dependencies.store.save(result, expectedRevision: nil)
    } catch {
      // 保存できなくても発話を失わないよう、本文はこの画面に残してコピーできるようにする
      unsavedText = refined
      failure = .saveFailed
      apply(.failed, token: saving)
      return
    }
    let dictation = dictationEvent(characterCount: refined.count)
    // 結果を確保した時点で履歴へ渡す（終わったセッションの印は `apply` の中で外れるため、先に読む）
    dependencies.history?.resultSecured(
      InputHistoryCandidate(
        sessionID: saving.sessionID, text: refined, rawText: text,
        refinementOutcome: mode == .raw ? .raw : .refined,
        securedAt: dependencies.date()),
      waitsForInsertion: historyWaitsForInsertion.contains(saving.sessionID))
    apply(.insertionCompleted, token: saving)
    capture = nil
    // 記録の口は待たずに受け取る
    dependencies.usage?.record(dictation)
    // 一覧の読み直しより前に持つ（読み直しで一覧にない結果の値を捨てるため）
    resultContexts[saving.sessionID] = SavedResultContext(
      mode: mode, refinement: ProcessingDestination(refinementFor: mode, route: route))
    await refreshResults()
  }

  /// 結果を保存した音声入力の統計（AI-08）。録音の時間は受け入れた音声の長さ。
  /// iOS は Claude で整形できなければ保存しない（端末内の整形に退避しない）ため、保存できたものは成功として記録する
  private func dictationEvent(characterCount: Int) -> UsageEvent {
    UsageEvent(
      occurredAt: dependencies.date(), purpose: .dictation, outcome: .succeeded,
      recordingSeconds: capture.map { UsageEvent.seconds(capturedDuration($0.audio)) },
      characterCount: characterCount)
  }

  /// 挿入前の結果（`target`）を、認識した直し方の指示で書き換えて保存し、直す前の結果は消す（iOS-04）。
  /// 書き換えられなければ、直す前の結果を残して失敗にする。端末内で代わりに書き換えない
  private func reviseAndSave(instruction: String, target: SessionID, token refining: SessionToken)
    async
  {
    let mode = sessionRefinementMode ?? refinementMode
    // 挿入を待っている結果だけを直す（挿入済み・挿入中・消された結果は直さない）
    let original = try? await dependencies.store.load(sessionID: target)
    // 読み込みを待つ間に取り消され、次の録音が始まっていれば、この録音の失敗を表示しない
    guard stateMachine.currentToken == refining else { return }
    guard let original, original.status == .ready, original.expiresAt > dependencies.date() else {
      failure = .revisionTargetMissing
      apply(.failed, token: refining)
      return
    }
    guard let revision = dependencies.cloudRevision else {
      failure = .revisionFailed(.configurationUnavailable)
      apply(.failed, token: refining)
      return
    }
    let outcome: CloudRevisionOutcome
    do {
      outcome = try await revision.revise(original.text, instruction: instruction)
    } catch {
      if stateMachine.currentToken == refining {
        apply(.failed, token: refining)
      }
      return
    }
    // 書き換えを待つ間にキャンセルされたセッションの結果は使わない
    guard stateMachine.currentToken == refining else { return }
    let revised: String
    switch outcome {
    case .revised(let text):
      revised = text
    case .failed(let notice):
      failure = .revisionFailed(notice)
      apply(.failed, token: refining)
      return
    }
    apply(.refinementCompleted, token: refining)
    guard let saving = stateMachine.currentToken else { return }
    // 直す前の結果の種類（Compose の下書き・指示だけ）を引き継ぐ（iOS-11）
    let result = SharedResult(
      sessionID: saving.sessionID, text: revised, createdAt: dependencies.date(),
      configuration: dependencies.resultConfiguration, kind: original.kind)
    do {
      try await dependencies.store.save(result, expectedRevision: nil)
    } catch {
      unsavedText = revised
      failure = .saveFailed
      apply(.failed, token: saving)
      return
    }
    // 挿入を待っている履歴は、直した結果の挿入を元の発話の挿入として受け付ける（直した結果は新しい履歴にしない）
    dependencies.history?.resultReplaced(target, by: saving.sessionID)
    apply(.insertionCompleted, token: saving)
    capture = nil
    // 直した結果だけを挿入候補にする。消せなくても、直した結果のほうが新しいためキーボードはそちらを出す
    _ = try? await dependencies.insertion.discard(sessionID: target)
    resultContexts[saving.sessionID] = SavedResultContext(
      mode: mode, refinement: ProcessingDestination(refinementFor: mode, route: .cloud))
    await refreshResults()
  }

  /// 話した指示に従って Claude で文章を作り、下書きとして保存する（iOS-11）。
  /// 作れなければ、Local Basic で整えた指示の文字起こしを「指示だけ」として保存し、理由を `refinementNotice` に残す。
  /// 端末内で代わりに文章を作らない。入力履歴には残さない（話したのは指示で、入れる文章ではないため）
  private func composeAndSave(instruction: String, token refining: SessionToken) async {
    let outcome: CloudComposeOutcome
    if let compose = dependencies.cloudCompose {
      do {
        outcome = try await compose.compose(instruction)
      } catch {
        if stateMachine.currentToken == refining {
          apply(.failed, token: refining)
        }
        return
      }
    } else {
      outcome = .failed(.configurationUnavailable)
    }
    // 作るのを待つ間にキャンセルされたセッションの結果は使わない
    guard stateMachine.currentToken == refining else { return }
    let text: String
    let kind: SharedResultKind
    switch outcome {
    case .drafted(let draft):
      text = draft
      kind = .draft
    case .failed(let notice):
      refinementNotice = notice
      let request = RefinementRequestPreparer(
        dictionary: nil, spokenSymbols: dependencies.spokenSymbols()
      ).prepare(transcript: instruction, mode: .natural)
      text = dependencies.refiner.refine(request)
      kind = .instructionOnly
    }
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      failure = .noSpeech
      apply(.failed, token: refining)
      return
    }
    apply(.refinementCompleted, token: refining)
    guard let saving = stateMachine.currentToken else { return }
    let result = SharedResult(
      sessionID: saving.sessionID, text: text, createdAt: dependencies.date(),
      configuration: dependencies.resultConfiguration, kind: kind)
    do {
      try await dependencies.store.save(result, expectedRevision: nil)
    } catch {
      unsavedText = text
      failure = .saveFailed
      apply(.failed, token: saving)
      return
    }
    apply(.insertionCompleted, token: saving)
    capture = nil
    resultContexts[saving.sessionID] = SavedResultContext(
      mode: .natural,
      refinement: ProcessingDestination(
        refinementFor: .natural, route: kind == .draft ? .cloud : .localOnly(.cloudNotConfigured)))
    await refreshResults()
  }

  private func apply(_ kind: SessionEvent.Kind, token: SessionToken) {
    do {
      _ = try stateMachine.handle(SessionEvent(token: token, kind: kind))
    } catch {
      assertionFailure("状態機械が許可しない遷移を依頼した")
    }
    phase = stateMachine.phase
    switch kind {
    case .insertionCompleted: finish(token.sessionID, .saved)
    case .failed: finish(token.sessionID, .failed(failure))
    case .recognitionCompleted, .refinementCompleted: break
    }
  }

  /// セッションの終わりを、待っているものに知らせる
  private func finish(_ sessionID: SessionID, _ outcome: SessionOutcome) {
    if historyWaitsForInsertion.remove(sessionID) != nil {
      // 挿入を待つ結果にならなかった（失敗・取り消し・声で直した）なら、待っている印を消す
      dependencies.history?.stopWaitingForInsertion(sessionID)
    }
    lastOutcome = (sessionID, outcome)
    for waiter in outcomeWaiters.removeValue(forKey: sessionID) ?? [] {
      waiter.resume(returning: outcome)
    }
  }
}

/// 本体アプリは入力欄へ挿入しない。`SharedResultInsertionCoordinator` は「この文章を消す」（`discard`）にだけ使い、
/// `insert` は呼ばない。呼ばれても挿入せず、確認できなかったとして返す
private struct MainAppDoesNotInsert: SharedResultTextInserter {
  func insert(
    _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> SharedResultInsertionConfirmation {
    .unknown
  }
}

/// 手で直した本文で置き換えた結果（iOS-05）。
public struct ResultReplacement: Hashable, Sendable {
  /// 直した本文を保存した結果のセッション
  public let sessionID: SessionID
  /// 置き換えたときに、直す前の結果がどうなっていたか
  public let original: Original
  /// 直す前の結果の種類。わからなければ `nil`
  public let kind: SharedResultKind?

  public init(sessionID: SessionID, original: Original, kind: SharedResultKind?) {
    self.sessionID = sessionID
    self.original = original
    self.kind = kind
  }

  /// 直す前の結果の状態
  public enum Original: Hashable, Sendable {
    /// 挿入を待っていた（置き換えるときに消した）
    case waiting
    /// 見つからなかった。消されたか、挿入済みの記録の後に削除されたかは区別できない
    case notFound
    /// 挿入済み（消した・コピーした記録を含む）
    case consumed
    /// キーボードが挿入中（猶予時間内）
    case inserting
    /// 挿入したかを確かめる必要がある（挿入結果が不明）
    case needsConfirmation
    /// 読めない・消せないなどで状態がわからない
    case unknown
  }

  /// 元のアプリに戻ったときに、キーボードに自動で入れてもらってよいか。
  ///
  /// 挿入を待っていたとき・見つからないときは `true`。見つからないのは、直している間にキーボードで消した場合が
  /// ほとんどで、そのときも直した文章を入れる（#299 の受け入れ条件）。挿入済みで削除された場合とは区別できないが、
  /// 自動で入れるのは2分以内に表示したキーボードの1回だけに限る。挿入済み・挿入中・確かめる必要がある・わからない
  /// ときは、同じ発話を2回入れないよう `false` にし、利用者がキーボードの確かめる画面から入れる。
  /// 整形結果のときだけ自動で入れる。Compose の下書き・指示だけ・種類がわからない結果は、利用者が選んで入れる（iOS-11）
  public var allowsAutomaticInsertion: Bool {
    kind == .refined && (original == .waiting || original == .notFound)
  }
}
