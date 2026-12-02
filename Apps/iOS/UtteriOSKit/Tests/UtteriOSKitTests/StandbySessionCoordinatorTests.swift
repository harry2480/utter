import Foundation
import Synchronization
import Testing
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 待機セッションの調停（iOS-04〜06, iAC-03・11）。
/// App Group・オーディオセッション・録音は差し替え、OS の API を使わずに確かめる。
@MainActor
struct StandbySessionCoordinatorTests {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)
  private let session = SessionID()
  private let signals = StubStandbySignals()
  private let audio = StubStandbyAudioSession()
  private let capture = StubStandbyCapture()
  /// テスト中に進める現在時刻
  private let clock = TestDate(Date(timeIntervalSince1970: 1_800_000_000))

  private func coordinator(
    _ configuration: StandbySessionConfiguration = StandbySessionConfiguration()
  ) -> StandbySessionCoordinator {
    let clock = clock
    return StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture, configuration: configuration,
      date: { clock.now })
  }

  private func command(
    _ sequence: Int64, _ action: StandbyCommand.Action, _ session: SessionID? = nil,
    at offset: TimeInterval = 0
  ) -> StandbyCommand {
    StandbyCommand(
      sequence: sequence, action: action, sessionID: session ?? self.session,
      issuedAt: start.addingTimeInterval(offset))
  }

  /// 待機を始めて、合図を1つ届ける
  private func standby(
    _ configuration: StandbySessionConfiguration = StandbySessionConfiguration()
  ) async -> StandbySessionCoordinator {
    let coordinator = coordinator(configuration)
    #expect(await coordinator.startStandby())
    return coordinator
  }

  private func advance(to offset: TimeInterval) {
    clock.set(start.addingTimeInterval(offset))
  }

  @Test("iOS-04: 待機を始めると、オーディオセッションを保ち、マイクの入力をミュートして状態を知らせる")
  func startStandbyMutesAndPublishes() async {
    let coordinator = await standby()

    #expect(coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .standby)
    #expect(audio.beganStandbyCount == 1)
    #expect(audio.isInputMuted == true)
    #expect(await signals.savedPhases() == [.standby])
  }

  @Test("iOS-05: 停止後の挿入のしかた（設定）を、状態に載せてキーボードへ知らせる")
  func publishesInsertionMode() async {
    let clock = clock
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture, insertionMode: { .preview },
      date: { clock.now })

    #expect(await coordinator.startStandby())

    #expect(await signals.savedStates().map(\.insertionMode) == [.preview])
  }

  @Test("iOS-04: 無操作で終える時間は、待機していないときだけ変えられる")
  func configurationChangesOnlyWhenOff() async {
    let coordinator = coordinator(StandbySessionConfiguration(idleTimeout: .seconds(60)))
    coordinator.updateConfiguration(StandbySessionConfiguration(idleTimeout: .seconds(10)))
    #expect(await coordinator.startStandby())
    // 待機の途中では変えない
    coordinator.updateConfiguration(StandbySessionConfiguration(idleTimeout: .seconds(1)))

    advance(to: 30)
    await coordinator.poll()
    #expect(coordinator.isStandingBy == false)  // 10秒の設定が効いている（1秒でも60秒でもない）
  }

  @Test("#267: 離れたことは書いた状態に残り、離れたセッションの結果は設定が自動でもプレビューとして知らせる")
  func detachedSessionPublishesPreview() async {
    let clock = clock
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture,
      configuration: StandbySessionConfiguration(keepsRecordingWhenKeyboardCloses: true),
      insertionMode: { .automatic }, date: { clock.now })
    #expect(await coordinator.startStandby())
    #expect(await signals.savedStates().last?.keepsRecordingWhenKeyboardCloses == true)

    await signals.setCommand(command(1, .start))
    advance(to: 0.1)
    await coordinator.poll()
    advance(to: 7)
    await coordinator.poll()

    #expect(capture.abandoned.isEmpty)
    #expect(coordinator.isRecordingDetached)
    let detached = await signals.savedStates().last
    #expect(detached?.phase == .recording)
    #expect(detached?.isDetached == true)
    #expect(detached?.insertionMode == .preview)

    await signals.setCommand(command(2, .stop, at: 8))
    advance(to: 8)
    await coordinator.poll()

    let done = await signals.savedStates().last
    #expect(done?.phase == .done)
    #expect(done?.insertionMode == .preview)
    #expect(coordinator.isRecordingDetached == false)
  }

  @Test("#267: 端末がロックされたら、録音を捨てる")
  func deviceLockAbandonsCapture() async {
    let coordinator = await standby(
      StandbySessionConfiguration(keepsRecordingWhenKeyboardCloses: true))
    await signals.setCommand(command(1, .start))
    advance(to: 0.1)
    await coordinator.poll()

    await coordinator.deviceLocked()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .deviceLocked)
    #expect(audio.isInputMuted == true)
  }

  @Test("iOS-04: 待機を始める前に書かれていた合図は、処理済みとして実行しない")
  func pendingCommandBeforeStandbyIgnored() async {
    await signals.setCommand(command(1, .start))

    let coordinator = await standby()
    await coordinator.poll()

    #expect(capture.begun.isEmpty)
    #expect(coordinator.hostPhase == .standby)
    #expect(audio.isInputMuted == true)
  }

  @Test("iOS-04: オーディオセッションを確保できなければ待機を始めない")
  func startStandbyFailsWithoutAudioSession() async {
    audio.failsToBeginStandby = true
    let coordinator = coordinator()

    #expect(await coordinator.startStandby() == false)
    #expect(!coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .off)
    #expect(await signals.savedPhases().isEmpty)
  }

  @Test("iAC-11: 開始の合図で録音を始めてミュートを外し、停止の合図で処理中→結果の状態を知らせる")
  func startAndStopCommand() async {
    let coordinator = await standby()

    await signals.setCommand(command(1, .start))
    advance(to: 0.1)
    await coordinator.poll()

    #expect(capture.begun == [session])
    #expect(audio.isInputMuted == false)
    #expect(coordinator.hostPhase == .recording)

    await signals.setCommand(command(2, .stop, at: 3))
    advance(to: 3)
    await coordinator.poll()

    #expect(capture.finished == [session])
    // 録音を止めたらミュートに戻す
    #expect(audio.isInputMuted == true)
    #expect(coordinator.hostPhase == .done)
    #expect(coordinator.failure == nil)
    // 認識・整形に時間がかかるため、処理中を先に知らせてから結果を知らせる
    #expect(await signals.savedPhases() == [.standby, .recording, .processing, .done])
  }

  @Test("iOS-04: 声で直す開始の合図は、目的を添えて録音を始める")
  func startCommandPassesPurpose() async {
    let coordinator = await standby()
    let target = SessionID()

    await signals.setCommand(
      StandbyCommand(
        sequence: 1, action: .start, sessionID: session, issuedAt: start,
        purpose: .revision(target: target)))
    advance(to: 0.1)
    await coordinator.poll()

    #expect(capture.begun == [session])
    #expect(capture.purposes == [.revision(target: target)])
  }

  @Test("iOS-04: 認識・整形・保存に失敗したら、理由を添えて失敗を知らせる")
  func processingFailurePublished() async {
    capture.failure = .processingFailed
    let coordinator = await standby()

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    await signals.setCommand(command(2, .stop))
    await coordinator.poll()

    #expect(coordinator.hostPhase == .failed)
    #expect(coordinator.failure == .processingFailed)
    #expect(await signals.savedFailures().last == .processingFailed)
  }

  @Test("iOS-06: 取り消しの合図が届いたら録音を捨てて、ミュートに戻す")
  func cancelCommandAbandonsCapture() async {
    let coordinator = await standby()

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    await signals.setCommand(command(2, .cancel))
    await coordinator.poll()

    #expect(capture.abandoned == [session])
    #expect(capture.finished.isEmpty)
    #expect(audio.isInputMuted == true)
    #expect(coordinator.hostPhase == .failed)
    #expect(coordinator.failure == .keyboardDismissed)
  }

  @Test("iOS-06: キーボードの生存の印が途絶えたら録音を捨てる")
  func heartbeatLostAbandonsCapture() async {
    let coordinator = await standby(
      StandbySessionConfiguration(keyboardHeartbeatTimeout: .seconds(5)))

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    await signals.setHeartbeat(KeyboardHeartbeat(sessionID: session, at: start))

    advance(to: 6)
    await coordinator.poll()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .keyboardHeartbeatLost)
  }

  @Test("iOS-06: 停止の合図が届かないまま録音の上限を超えたら捨てる")
  func captureLimitAbandonsCapture() async {
    let coordinator = await standby(
      StandbySessionConfiguration(maxCaptureDuration: .seconds(120)))

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    // 生存の印は届き続けているが、停止の合図が来ない
    await signals.setHeartbeat(KeyboardHeartbeat(sessionID: session, at: start))

    advance(to: 121)
    await signals.setHeartbeat(
      KeyboardHeartbeat(sessionID: session, at: start.addingTimeInterval(121)))
    await coordinator.poll()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .captureLimitExceeded)
  }

  @Test("iOS-04: 無操作が続いたら待機を終え、オーディオセッションを手放す")
  func idleTimeoutEndsStandby() async {
    let coordinator = await standby(StandbySessionConfiguration(idleTimeout: .seconds(300)))

    advance(to: 301)
    await coordinator.poll()

    #expect(audio.endedStandbyCount == 1)
    #expect(!coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .off)
    #expect(await signals.savedPhases().last == .off)
  }

  @Test("iOS-04: 利用者が録音中に待機を終えたら、録音を捨ててオーディオセッションを手放す")
  func endStandbyWhileRecording() async {
    let coordinator = await standby()

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    await coordinator.endStandby()

    #expect(capture.abandoned == [session])
    #expect(audio.endedStandbyCount == 1)
    #expect(coordinator.hostPhase == .off)
  }

  @Test("iOS-PERF-03: 録音中にオーディオの割り込みが始まったら録音を捨てる")
  func interruptionAbandonsCapture() async {
    let coordinator = await standby()

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    await coordinator.interruptionBegan()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .interrupted)
    // 待機は続ける（オーディオセッションは手放さない）
    #expect(audio.endedStandbyCount == 0)
    #expect(coordinator.isStandingBy)
  }

  @Test("iOS-04: 合図を読めなくても、録音の上限と生存の印の途絶は確かめる")
  func checksLimitsWhenCommandUnreadable() async {
    let coordinator = await standby(
      StandbySessionConfiguration(keyboardHeartbeatTimeout: .seconds(5)))

    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    #expect(capture.begun == [session])

    // 端末のロック中などで読めない
    await signals.setReadFailure(true)
    advance(to: 6)
    await coordinator.poll()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .keyboardHeartbeatLost)
  }

  @Test("iOS-04: 状態を書けなくても待機は続ける")
  func keepsStandbyWhenHostStateUnwritable() async {
    await signals.setWriteFailure(true)
    let coordinator = await standby()

    #expect(coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .standby)

    await signals.setCommand(command(1, .start))
    await coordinator.poll()

    #expect(capture.begun == [session])
    #expect(coordinator.hostPhase == .recording)
  }

  @Test("iOS-04: 待機中は、処理がなくても状態を書き直して本体アプリが生きていることを知らせる")
  func republishesHostStateWhileIdle() async {
    let coordinator = await standby()

    advance(to: 5)
    await coordinator.poll()

    let saved = await signals.savedStates()
    #expect(saved.count == 2)
    #expect(saved.last?.phase == .standby)
    #expect(saved.last?.updatedAt == start.addingTimeInterval(5))
  }

  @Test("iOS-04: 始める途中に重ねて始める操作を受けても、オーディオセッションを二重に確保しない")
  func startStandbyIgnoredWhileStarting() async {
    await signals.setHoldsLoad(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    // 合図の読み直しで止まっている間に、もう一度始める操作を受ける
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    #expect(await coordinator.startStandby())
    #expect(audio.beganStandbyCount == 1)

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .standby)
  }

  @Test("iOS-04: 始める途中に待機を終える操作を受けたら、始めたうえで終える")
  func endStandbyRequestedWhileStarting() async {
    await signals.setHoldsLoad(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    await coordinator.endStandby()

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(audio.endedStandbyCount == 1)
    #expect(!coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .off)
  }

  @Test("iOS-04: 待機に移ったあとの終える操作は、状態の書き込みを待たずに効く")
  func endStandbyAppliedAfterStandbyBegan() async {
    await signals.setHoldsSave(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    // 状態の書き込みで止まっている間に終える操作を受ける
    #expect(await waitUntil { coordinator.hostPhase == .standby })
    let ending = Task { await coordinator.endStandby() }

    #expect(await waitUntil { audio.endedStandbyCount == 1 })
    #expect(!coordinator.isStandingBy)

    await signals.releaseSave()
    #expect(await starting.value)
    await ending.value

    // 書き込みは始めた順に完了するため、共有ファイルに残る最後の状態は待機していない状態
    #expect(await signals.savedPhases() == [.standby, .off])
  }

  @Test("iOS-04: 待機していないときは、合図を読まない")
  func pollIgnoredWhileOff() async {
    let coordinator = coordinator()
    await signals.setCommand(command(1, .start))

    await coordinator.poll()

    #expect(capture.begun.isEmpty)
    #expect(await signals.savedPhases().isEmpty)
  }

  @Test("iOS-PERF-03・#248: 割り込みが終わったら待機のオーディオを取り戻し、待機を続ける")
  func interruptionEndedRestores() async {
    let coordinator = await standby()

    await coordinator.interruptionEnded()

    #expect(audio.restored == [.interruptionEnded])
    #expect(coordinator.isStandingBy)
    #expect(!coordinator.endedByAudioLoss)
    #expect(audio.endedStandbyCount == 0)
  }

  @Test("iOS-PERF-03・#248: 割り込みの後に取り戻せなければ、待機を終えて理由を残す。次に始めたら消す")
  func interruptionEndedFailureEndsStandby() async {
    let coordinator = await standby()
    audio.restores = false

    await coordinator.interruptionEnded()

    #expect(!coordinator.isStandingBy)
    #expect(coordinator.hostPhase == .off)
    #expect(coordinator.endedByAudioLoss)
    // 片付け（ミュートを外してセッションを手放す）は、取り戻しの後に待機を終える処理で行う
    #expect(Array(audio.calls.suffix(2)) == ["restore", "end"])
    #expect(await signals.savedPhases().last == .off)
    // 終えた後の読み直しでは何もしない
    await coordinator.poll()
    #expect(audio.restored.count == 1)

    audio.restores = true
    #expect(await coordinator.startStandby())
    #expect(!coordinator.endedByAudioLoss)
  }

  @Test("iOS-PERF-03・#248: 録音中にメディアサービスがリセットされたら、録音を捨ててから待機のオーディオを作り直す")
  func mediaServicesResetAbandonsAndRestores() async {
    let coordinator = await standby()
    await signals.setCommand(command(1, .start))
    await coordinator.poll()

    await coordinator.mediaServicesWereReset()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .interrupted)
    #expect(audio.restored == [.mediaServicesReset])
    #expect(audio.isInputMuted == true)
    // 捨てる録音をミュートしてから取り戻す
    #expect(Array(audio.calls.suffix(2)) == ["mute", "restore"])
    #expect(coordinator.isStandingBy)
  }

  @Test("iOS-PERF-03・#248: リセットの後に作り直せなければ、待機を終える")
  func mediaServicesResetFailureEndsStandby() async {
    let coordinator = await standby()
    audio.restores = false

    await coordinator.mediaServicesWereReset()

    #expect(!coordinator.isStandingBy)
    #expect(coordinator.endedByAudioLoss)
    #expect(audio.endedStandbyCount == 1)
  }

  @Test("#248: 待機していなければ、割り込みの終わり・リセットで何もしない")
  func restoreIgnoredWhenOff() async {
    let coordinator = coordinator()

    await coordinator.interruptionEnded()
    await coordinator.mediaServicesWereReset()

    #expect(audio.restored.isEmpty)
    #expect(!coordinator.endedByAudioLoss)
    #expect(await signals.savedPhases().isEmpty)
  }

  @Test("#248: 待機を始める途中に届いた割り込みの終わり・リセットは、始めた後にリセットとして取り戻す")
  func restoreRequestedWhileStarting() async {
    await signals.setHoldsLoad(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    await coordinator.mediaServicesWereReset()
    await coordinator.interruptionEnded()
    #expect(audio.restored.isEmpty)

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(audio.restored == [.mediaServicesReset])
    #expect(coordinator.isStandingBy)
  }

  @Test("#248: 待機を始める途中に届いたものを、始めた後に取り戻せなければ待機を終える")
  func restoreRequestedWhileStartingFails() async {
    await signals.setHoldsLoad(true)
    audio.restores = false
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    await coordinator.interruptionEnded()

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(!coordinator.isStandingBy)
    #expect(coordinator.endedByAudioLoss)
    #expect(audio.endedStandbyCount == 1)
  }

  @Test("#248: 録音中に割り込みの終わりが届いたら（始まりが届かなかったときなど）、録音を捨ててから取り戻す")
  func interruptionEndedWhileRecordingAbandons() async {
    let coordinator = await standby()
    await signals.setCommand(command(1, .start))
    await coordinator.poll()

    await coordinator.interruptionEnded()

    #expect(capture.abandoned == [session])
    #expect(coordinator.failure == .interrupted)
    #expect(audio.restored == [.interruptionEnded])
    #expect(coordinator.isStandingBy)
  }

  @Test("#248: 録音中のリセットで作り直せなければ、録音を捨てて待機を終える")
  func mediaServicesResetWhileRecordingFailure() async {
    let coordinator = await standby()
    await signals.setCommand(command(1, .start))
    await coordinator.poll()
    audio.restores = false

    await coordinator.mediaServicesWereReset()

    #expect(capture.abandoned == [session])
    #expect(!coordinator.isStandingBy)
    #expect(coordinator.endedByAudioLoss)
    #expect(await signals.savedPhases().last == .off)
  }

  @Test("#248: 待機を始める途中に終える操作と取り戻すきっかけを両方受けたら、終えるほうを優先し、取り戻さない")
  func endWinsOverRestoreWhileStarting() async {
    await signals.setHoldsLoad(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    await coordinator.mediaServicesWereReset()
    await coordinator.endStandby()

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(audio.restored.isEmpty)
    #expect(!coordinator.isStandingBy)
    #expect(!coordinator.endedByAudioLoss)
  }

  @Test("#248: 待機を始める途中に割り込みの終わり→リセットの順で届いても、リセットとして取り戻す")
  func resetAfterInterruptionEndWhileStarting() async {
    await signals.setHoldsLoad(true)
    let coordinator = coordinator()

    let starting = Task { await coordinator.startStandby() }
    #expect(await waitUntil { audio.beganStandbyCount == 1 })
    await coordinator.interruptionEnded()
    await coordinator.mediaServicesWereReset()

    await signals.releaseLoad()
    #expect(await starting.value)
    #expect(audio.restored == [.mediaServicesReset])
  }

  @Test("iOS-11: Compose を使えない（同意の撤回など）ときは、Compose の開始の合図を受けても録音せず、理由を知らせる")
  func composeUnavailableDoesNotRecord() async {
    let clock = clock
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture,
      composeAvailability: { .consentNotGranted }, date: { clock.now })
    #expect(await coordinator.startStandby())

    await signals.setCommand(
      StandbyCommand(
        sequence: 1, action: .start, sessionID: session, issuedAt: start, purpose: .compose))
    advance(to: 0.1)
    await coordinator.poll()

    #expect(capture.begun.isEmpty)
    #expect(audio.isInputMuted == true)
    #expect(coordinator.failure == .composeUnavailable)
    #expect(await signals.savedFailures().last == .composeUnavailable)
  }

  @Test("iOS-11: Compose を使えなくても、音声入力の開始の合図では今までどおり録音する")
  func composeUnavailableKeepsDictation() async {
    let clock = clock
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture,
      composeAvailability: { .apiKeyNotSet }, date: { clock.now })
    #expect(await coordinator.startStandby())

    await signals.setCommand(command(1, .start))
    advance(to: 0.1)
    await coordinator.poll()

    #expect(capture.begun == [session])
    #expect(capture.purposes == [.dictation])
  }

  @Test("iOS-11: Compose を使えるときは、Compose の開始の合図で録音を始める")
  func composeAvailableRecords() async {
    let clock = clock
    let coordinator = StandbySessionCoordinator(
      signals: signals, audio: audio, capture: capture,
      composeAvailability: { .available }, date: { clock.now })
    #expect(await coordinator.startStandby())

    await signals.setCommand(
      StandbyCommand(
        sequence: 1, action: .start, sessionID: session, issuedAt: start, purpose: .compose))
    advance(to: 0.1)
    await coordinator.poll()

    #expect(capture.begun == [session])
    #expect(capture.purposes == [.compose])
  }
}

/// 進められる実時刻。待機セッションの時間の判定に使う
final class TestDate: Sendable {
  private let current: Mutex<Date>

  init(_ now: Date) {
    current = Mutex(now)
  }

  var now: Date { current.withLock { $0 } }

  func set(_ now: Date) {
    current.withLock { $0 = now }
  }
}

/// App Group の代わり。合図・生存の印をテストから置き、書かれた状態を記録する。
actor StubStandbySignals: StandbySessionSignals {
  struct AccessDenied: Error {}

  private var command: StandbyCommand?
  private var heartbeat: KeyboardHeartbeat?
  private var states: [StandbyHostState] = []
  private var readFails = false
  private var writeFails = false
  private var holdsLoad = false
  private var loadGate: CheckedContinuation<Void, Never>?
  private var holdsSave = false
  private var saveGates: [CheckedContinuation<Void, Never>] = []

  func setCommand(_ command: StandbyCommand) {
    self.command = command
  }

  func setHeartbeat(_ heartbeat: KeyboardHeartbeat) {
    self.heartbeat = heartbeat
  }

  /// 設定すると、合図・生存の印を読めなくする（端末のロック中など）
  func setReadFailure(_ fails: Bool) {
    readFails = fails
  }

  /// 設定すると、状態を書けなくする
  func setWriteFailure(_ fails: Bool) {
    writeFails = fails
  }

  func savedStates() -> [StandbyHostState] { states }
  func savedPhases() -> [StandbyHostState.Phase] { states.map(\.phase) }
  func savedFailures() -> [StandbyFailure] { states.compactMap(\.failure) }

  /// 設定すると、合図の読みを `releaseLoad()` まで止める（開始の途中の割り込みを試す）
  func setHoldsLoad(_ holds: Bool) {
    holdsLoad = holds
  }

  /// 止めていた合図の読みを進める
  func releaseLoad() {
    let gate = loadGate
    loadGate = nil
    holdsLoad = false
    gate?.resume()
  }

  func loadCommand() async throws -> StandbyCommand? {
    if readFails { throw AccessDenied() }
    if holdsLoad {
      await withCheckedContinuation { loadGate = $0 }
    }
    return command
  }

  func loadHeartbeat() throws -> KeyboardHeartbeat? {
    if readFails { throw AccessDenied() }
    return heartbeat
  }

  /// 設定すると、状態の書き込みを `releaseSave()` まで止める（書き込み中の割り込みを試す）
  func setHoldsSave(_ holds: Bool) {
    holdsSave = holds
  }

  /// 止めていた状態の書き込みをすべて進める
  func releaseSave() {
    holdsSave = false
    let gates = saveGates
    saveGates = []
    for gate in gates {
      gate.resume()
    }
  }

  func saveHostState(_ state: StandbyHostState) async throws {
    if writeFails { throw AccessDenied() }
    if holdsSave {
      await withCheckedContinuation { saveGates.append($0) }
    }
    states.append(state)
  }

}

/// 待機中のオーディオセッションの代わり。
@MainActor
final class StubStandbyAudioSession: StandbyAudioSession {
  struct Unavailable: Error {}

  var failsToBeginStandby = false
  /// `restoreStandby` が取り戻せたと返すか
  var restores = true
  private(set) var beganStandbyCount = 0
  private(set) var endedStandbyCount = 0
  private(set) var isInputMuted: Bool?
  private(set) var restored: [StandbyAudioDisruption] = []
  /// 呼ばれた順（取り戻し・終える処理の順を確かめる）
  private(set) var calls: [String] = []

  func beginStandby() throws {
    if failsToBeginStandby { throw Unavailable() }
    beganStandbyCount += 1
  }

  func endStandby() {
    endedStandbyCount += 1
    calls.append("end")
  }

  func setInputMuted(_ muted: Bool) {
    isInputMuted = muted
    calls.append(muted ? "mute" : "unmute")
  }

  func restoreStandby(after disruption: StandbyAudioDisruption) -> Bool {
    restored.append(disruption)
    calls.append("restore")
    return restores
  }
}

/// 録音と、その後の認識・整形・保存の代わり。
@MainActor
final class StubStandbyCapture: StandbyCapturing {
  /// `finishCapture` が返す失敗の理由
  var failure: StandbyFailure?
  private(set) var begun: [SessionID] = []
  /// 始めた録音の目的（`begun` と同じ順）
  private(set) var purposes: [StandbyPurpose] = []
  private(set) var finished: [SessionID] = []
  private(set) var abandoned: [SessionID] = []
  /// 入力履歴への保存を挿入まで待たせたセッション
  private(set) var heldForHistory: [SessionID] = []

  func holdHistoryUntilInserted(_ sessionID: SessionID) {
    heldForHistory.append(sessionID)
  }

  func beginCapture(_ sessionID: SessionID) {
    beginCapture(sessionID, purpose: .dictation)
  }

  func beginCapture(_ sessionID: SessionID, purpose: StandbyPurpose) {
    begun.append(sessionID)
    purposes.append(purpose)
  }

  func finishCapture(_ sessionID: SessionID) async -> StandbyFailure? {
    finished.append(sessionID)
    return failure
  }

  func abandonCapture(_ sessionID: SessionID) {
    abandoned.append(sessionID)
  }
}
