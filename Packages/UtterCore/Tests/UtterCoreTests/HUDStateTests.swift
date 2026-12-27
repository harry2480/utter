import Testing

@testable import UtterCore

struct HUDStateTests {
  let t0 = ContinuousClock.now

  @Test("REC-05: 最大録音時間で自動停止したら、処理中に通知を表示する")
  func showsLimitNoticeWhileProcessing() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    let limit = t0 + SessionConfiguration.defaultMaxRecordingDuration
    machine.stopRecordingIfLimitReached(at: limit)
    hud.update(from: machine, at: limit)

    #expect(
      hud.content(at: limit)
        == HUDContent(status: .recognizing, notice: .maxRecordingDurationReached))

    _ = try machine.handle(event(machine, .recognitionCompleted))
    hud.update(from: machine, at: limit)
    #expect(
      hud.content(at: limit) == HUDContent(status: .refining, notice: .maxRecordingDurationReached))
  }

  @Test("REC-05: 上限到達のセッションが完了した後も、設定した時間だけ通知を残す")
  func keepsLimitNoticeAfterCompletion() throws {
    let configuration = try HUDConfiguration(
      errorDisplayDuration: .seconds(3), limitNoticeDisplayDuration: .seconds(4))
    var hud = HUDState(configuration: configuration)
    var machine = try machineInserting(after: .bufferLimit)
    hud.update(from: machine, at: t0)
    #expect(hud.content(at: t0) == HUDContent(status: .inserting, notice: .audioBufferLimitReached))

    _ = try machine.handle(event(machine, .insertionCompleted))
    hud.update(from: machine, at: t0 + .seconds(1))

    #expect(hud.noticeExpiry == t0 + .seconds(5))
    #expect(
      hud.content(at: t0 + .seconds(4)) == HUDContent(status: nil, notice: .audioBufferLimitReached)
    )
    #expect(hud.content(at: t0 + .seconds(5)) == nil)

    // 待機のまま再度反映しても通知は消えない
    hud.update(from: machine, at: t0 + .seconds(2))
    #expect(
      hud.content(at: t0 + .seconds(2)) == HUDContent(status: nil, notice: .audioBufferLimitReached)
    )
  }

  @Test("REC-03: 失敗の理由を停止理由の通知より優先し、失敗の表示を終えるまで保つ")
  func failureNoticeIsKeptWhileShowingError() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    machine.stopRecordingAtBufferLimit()
    _ = try machine.handle(event(machine, .failed))

    hud.update(from: machine, failureNotice: .speechRecognitionNotConfigured, at: t0)
    #expect(
      hud.content(at: t0)
        == HUDContent(status: .failed(.recognition), notice: .speechRecognitionNotConfigured))

    // 同じ失敗の表示中に理由なしで反映しても消さない
    hud.update(from: machine, at: t0 + .seconds(1))
    #expect(hud.content(at: t0 + .seconds(1))?.notice == .speechRecognitionNotConfigured)

    machine.dismissError()
    hud.update(from: machine, at: t0 + .seconds(4))
    #expect(hud.content(at: t0 + .seconds(4)) == nil)

    // 次のセッションの失敗には持ち越さない
    machine.start(at: t0 + .seconds(5))
    hud.update(from: machine, failureNotice: .microphoneAccessDenied, at: t0 + .seconds(5))
    #expect(hud.content(at: t0 + .seconds(5)) == HUDContent(status: .recording, notice: nil))
    _ = try machine.handle(event(machine, .failed))
    hud.update(from: machine, at: t0 + .seconds(6))
    #expect(
      hud.content(at: t0 + .seconds(6)) == HUDContent(status: .failed(.recording), notice: nil))
  }

  @Test("REC-03: 表示時間の設定は正の値だけを受け付ける")
  func rejectsNonPositiveDurations() {
    #expect(throws: HUDConfigurationError.nonPositiveErrorDisplayDuration) {
      try HUDConfiguration(errorDisplayDuration: .zero, limitNoticeDisplayDuration: .seconds(1))
    }
    #expect(throws: HUDConfigurationError.nonPositiveLimitNoticeDisplayDuration) {
      try HUDConfiguration(
        errorDisplayDuration: .seconds(1), limitNoticeDisplayDuration: .seconds(-1))
    }
    let defaults = HUDConfiguration()
    #expect(defaults.errorDisplayDuration == HUDConfiguration.defaultErrorDisplayDuration)
    #expect(
      defaults.limitNoticeDisplayDuration == HUDConfiguration.defaultLimitNoticeDisplayDuration)
  }

  @Test("AC-16: キャンセル・完了済みのセッションや別のセッションの退避は反映しない")
  func ignoresFallbackForInactiveSession() throws {
    var hud = HUDState()
    var machine = try machineRefining(after: .manual)
    hud.update(from: machine, at: t0)
    let cancelled = try #require(machine.activeSession).id

    machine.cancel()
    hud.update(from: machine, at: t0)
    hud.recordRefinementFallback(.timeout, for: cancelled)
    #expect(hud.content(at: t0) == nil)

    machine.start(at: t0 + .seconds(1))
    hud.update(from: machine, at: t0 + .seconds(1))
    hud.recordRefinementFallback(.timeout, for: cancelled)
    #expect(hud.content(at: t0 + .seconds(1)) == HUDContent(status: .recording, notice: nil))
  }

  @Test("AC-16: 整形中を反映する前・整形中でないときの退避は反映しない")
  func ignoresFallbackOutsideRefining() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    machine.stopRecording(at: t0)
    hud.update(from: machine, at: t0)
    let session = try #require(machine.activeSession).id

    // 認識中
    hud.recordRefinementFallback(.timeout, for: session)
    #expect(hud.content(at: t0) == HUDContent(status: .recognizing, notice: nil))

    // 整形中になったが、HUD へまだ反映していない
    _ = try machine.handle(event(machine, .recognitionCompleted))
    hud.recordRefinementFallback(.timeout, for: session)
    hud.update(from: machine, at: t0)
    #expect(hud.content(at: t0) == HUDContent(status: .refining, notice: nil))

    // 整形が失敗した後
    _ = try machine.handle(event(machine, .failed))
    hud.update(from: machine, at: t0)
    hud.recordRefinementFallback(.timeout, for: session)
    #expect(hud.content(at: t0) == HUDContent(status: .failed(.refinement), notice: nil))
  }

  @Test("AC-16: 新しいセッションを始めたら前のセッションの退避を引き継がない")
  func newSessionDoesNotInheritFallback() throws {
    var hud = HUDState()
    var machine = try machineRefining(after: .manual)
    hud.update(from: machine, at: t0)
    hud.recordRefinementFallback(.quotaExceeded, for: try #require(machine.activeSession).id)
    _ = try machine.handle(event(machine, .refinementCompleted))
    hud.update(from: machine, at: t0)
    _ = try machine.handle(event(machine, .insertionCompleted))
    hud.update(from: machine, at: t0)

    machine.start(at: t0 + .seconds(1))
    hud.update(from: machine, at: t0 + .seconds(1))
    machine.stopRecording(at: t0 + .seconds(2))
    _ = try machine.handle(event(machine, .recognitionCompleted))
    hud.update(from: machine, at: t0 + .seconds(2))

    #expect(hud.content(at: t0 + .seconds(2)) == HUDContent(status: .refining, notice: nil))
  }

  @Test("REC-04: 音声がないまま割り込みで中止したら、失敗と理由を表示する")
  func showsAbortedInterruptionNotice() {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    machine.handleInterruption(
      .systemWillSleep, capturedAudioDuration: .zero, policy: RecordingInterruptionPolicy())
    hud.update(from: machine, at: t0)

    #expect(
      hud.content(at: t0)
        == HUDContent(status: .failed(.recording), notice: .recordingInterrupted(.systemSleep)))
    #expect(hud.errorDismissDeadline == t0.advanced(by: hud.configuration.errorDisplayDuration))
  }

  // MARK: - Realtime Direct

  @Test("AC-15: 録音中に Realtime Direct を無効にしたら、録音中から挿入中まで通知を出し、完了後もしばらく残す")
  func showsRealtimeDirectFallbackUntilCompletion() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    hud.update(from: machine, at: t0)
    let session = try #require(machine.activeSession)

    hud.recordRealtimeDirectFallback(.unsupportedTarget, for: session.id)
    let notice = HUDNotice.realtimeDirectDisabled(.unsupportedTarget)
    #expect(hud.content(at: t0) == HUDContent(status: .recording, notice: notice))

    machine.stopRecording(at: t0)
    _ = try machine.handle(event(machine, .recognitionCompleted))
    hud.update(from: machine, at: t0)
    hud.recordRefinementFallback(.timeout, for: session.id)
    #expect(
      hud.content(at: t0)
        == HUDContent(status: .refining, notices: [notice, .refinementFellBack(.timeout)]))

    _ = try machine.handle(event(machine, .refinementCompleted))
    hud.update(from: machine, at: t0)
    _ = try machine.handle(event(machine, .insertionCompleted))
    hud.update(from: machine, at: t0)
    #expect(
      hud.content(at: t0)
        == HUDContent(status: nil, notices: [notice, .refinementFellBack(.timeout)]))
  }

  @Test("AC-15: 別のセッション・待機中の Realtime Direct の通知は反映せず、次のセッションに残さない")
  func ignoresRealtimeDirectFallbackForInactiveSession() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    hud.recordRealtimeDirectFallback(.sensitiveInput, for: SessionID())
    machine.start(at: t0)
    hud.update(from: machine, at: t0)
    hud.recordRealtimeDirectFallback(.sensitiveInput, for: SessionID())
    #expect(hud.content(at: t0) == HUDContent(status: .recording, notice: nil))

    hud.recordRealtimeDirectFallback(.sensitiveInput, for: try #require(machine.activeSession).id)
    _ = machine.cancel()
    hud.update(from: machine, at: t0)
    machine.start(at: t0)
    hud.update(from: machine, at: t0)
    #expect(hud.content(at: t0) == HUDContent(status: .recording, notice: nil))
  }

  @Test("7章, AC-12: 録音を始めなかったら、待機中のまま通知を設定した時間だけ残す")
  func showsRecordingSuppressed() {
    var hud = HUDState()
    hud.update(from: SessionStateMachine(), at: t0)

    hud.recordRecordingSuppressed(.secureField, at: t0)

    #expect(
      hud.content(at: t0)
        == HUDContent(status: nil, notice: .recordingSuppressed(.secureField)))
    #expect(hud.noticeExpiry == t0 + HUDConfiguration.defaultLimitNoticeDisplayDuration)
    #expect(hud.content(at: t0 + HUDConfiguration.defaultLimitNoticeDisplayDuration) == nil)
  }

  @Test("7章, AC-12: 録音を始めなかった通知は、残していた通知を置き換え、次のセッションを始めたら消す")
  func recordingSuppressedReplacesLingeringNotice() throws {
    var hud = HUDState()
    var machine = try machineInserting(after: .bufferLimit)
    hud.update(from: machine, at: t0)
    _ = try machine.handle(event(machine, .insertionCompleted))
    hud.update(from: machine, at: t0)
    #expect(hud.content(at: t0)?.notices == [.audioBufferLimitReached])

    hud.recordRecordingSuppressed(.excludedApp, at: t0 + .seconds(1))
    #expect(hud.content(at: t0 + .seconds(1))?.notices == [.recordingSuppressed(.excludedApp)])

    machine.start(at: t0 + .seconds(2))
    hud.update(from: machine, at: t0 + .seconds(2))
    #expect(hud.content(at: t0 + .seconds(2)) == HUDContent(status: .recording, notice: nil))
  }

  @Test("7章, AC-12: 録音中〜失敗の表示中に録音を始めなかった通知は反映しない")
  func ignoresRecordingSuppressedDuringSession() {
    var hud = HUDState()
    var machine = SessionStateMachine()
    machine.start(at: t0)
    hud.update(from: machine, at: t0)

    hud.recordRecordingSuppressed(.secureField, at: t0)

    #expect(hud.content(at: t0) == HUDContent(status: .recording, notice: nil))
  }

  // MARK: - Helpers

  enum Stop {
    case manual
    case bufferLimit
  }

  private func machineInserting(after stop: Stop) throws -> SessionStateMachine {
    var machine = try machineRefining(after: stop)
    _ = try machine.handle(event(machine, .refinementCompleted))
    return machine
  }

  private func machineRefining(after stop: Stop) throws -> SessionStateMachine {
    var machine = SessionStateMachine()
    machine.start(at: t0)
    switch stop {
    case .manual: machine.stopRecording(at: t0)
    case .bufferLimit: machine.stopRecordingAtBufferLimit()
    }
    _ = try machine.handle(event(machine, .recognitionCompleted))
    return machine
  }

  private func event(_ machine: SessionStateMachine, _ kind: SessionEvent.Kind) throws
    -> SessionEvent
  {
    SessionEvent(token: try #require(machine.currentToken), kind: kind)
  }
}
