import AVFoundation
import AppKit
import UtterCore
import UtterSpeech

/// `AVAudioEngine` でマイクから録音する macOS の `AudioRecorder`（REC-04, REC-05）。
///
/// - 録音を始めるたびに使用許可を確かめ、未確認なら要求する。許可がなければ録音しない（PERM-01）
/// - 入力機器の音声をモノラルにまとめ（`AudioDownmix`）、入力感度の倍率をかけ（`AudioGain`, REC-07）、
///   16kHz に変換して（`MonoResampler`）、`AudioRecordingPipeline` で 100ms ごとのチャンクにして上限つきで流す（REC-05）。
///   倍率は録音を始める時点の入力感度で決め、録音の途中では変えない（HUD の音量にも倍率をかけた後の値が出る）
/// - 次の通知で録音を止め（変換器に残った音声も流してから）、`AudioRecordingEnd.reason` の `.interrupted(_:)` で知らせる。
///   自動で再開しない。
///   値は `MacRecordingInterruptions`。対応は docs/アーキテクチャ.md の「macOS の録音（AVAudioEngine）」を参照
///   - `AVAudioEngineConfigurationChange`（入力機器の切断・既定の入力機器の変更・形式の変更。エンジンは止まっている）
///   - `NSWorkspace.willSleepNotification`（スリープ）
/// - 音声はメモリ上で流すだけで、ファイルやログには出さない
actor AVAudioEngineRecorder: AudioRecorder {
  private let microphone: any MicrophoneAccess
  private var phase: Phase = .idle
  private var lastAttempt: UInt64 = 0
  /// 次に始める録音で使う入力感度（REC-07）。録音中に変えても、その録音には効かない
  private var inputSensitivity: LatestRevisionValue<InputSensitivity>

  private enum Phase {
    case idle
    /// 使用許可の確認・要求を待っている
    case starting(attempt: UInt64)
    case recording(ActiveRecording)
  }

  private struct ActiveRecording {
    let attempt: UInt64
    let engine: AVAudioEngine
    let resampler: MonoResampler
    let pipeline: AudioRecordingPipeline
    let configurationObserver: any NSObjectProtocol
    let sleepObserver: any NSObjectProtocol
  }

  /// 1回のコールバックで受け取るフレーム数の目安（OS が変えることがある）
  private static let tapBufferSize: AVAudioFrameCount = 4_096

  init(
    microphone: any MicrophoneAccess = AVMicrophoneAccess(),
    inputSensitivity: InputSensitivity = .standard
  ) {
    self.microphone = microphone
    self.inputSensitivity = LatestRevisionValue(inputSensitivity)
  }

  /// 次に始める録音から使う入力感度を変える（REC-07）。進行中の録音は変えない。
  /// 設定の変更ごとに別のタスクから呼ばれ、届く順が変更の順と食い違うことがあるため、
  /// `revision`（変更の順に増える番号）が最後に受け取ったもの以下なら、古い値として捨てる
  func useInputSensitivity(_ sensitivity: InputSensitivity, revision: UInt64) {
    inputSensitivity.apply(sensitivity, revision: revision)
  }

  func start(buffer: AudioStreamBuffer) async throws(AudioRecorderError) -> AudioRecording {
    // 上限到達・割り込みで終わった録音の片付けがまだなら、ここで片付けて次の録音を始められるようにする
    if case .recording(let active) = phase, active.pipeline.isEnded { tearDown(active.attempt) }
    guard case .idle = phase else { throw .alreadyRecording }
    lastAttempt += 1
    let attempt = lastAttempt
    phase = .starting(attempt: attempt)

    do throws(AudioRecorderError) {
      try await microphone.ensureAccess()
    } catch {
      if isStarting(attempt) { phase = .idle }
      throw error
    }
    // 許可を待つ間に stop() が呼ばれていたら始めない
    guard isStarting(attempt) else { throw .cancelled }

    do throws(AudioRecorderError) {
      let (active, recording) = try makeRecording(buffer: buffer, attempt: attempt)
      phase = .recording(active)
      // 始めた直後に止まっていたら（構成変更など）、ここで片付ける
      if active.pipeline.isEnded { tearDown(attempt) }
      return recording
    } catch {
      phase = .idle
      throw error
    }
  }

  func stop() {
    switch phase {
    case .idle:
      return
    case .starting:
      phase = .idle
    case .recording(let active):
      tearDown(active.attempt)
    }
  }

  private func isStarting(_ attempt: UInt64) -> Bool {
    guard case .starting(let current) = phase else { return false }
    return current == attempt
  }

  private func makeRecording(
    buffer: AudioStreamBuffer, attempt: UInt64
  ) throws(AudioRecorderError) -> (ActiveRecording, AudioRecording) {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw .inputDeviceUnavailable }
    guard
      let resampler = MonoResampler(
        inputSampleRate: format.sampleRate,
        outputSampleRate: Double(AudioRecordingPipeline.defaultSampleRate))
    else { throw .startFailed }

    let (pipeline, recording) = AudioRecordingPipeline.make(buffer: buffer) { [weak self] _ in
      // 上限到達・割り込み・受け手の破棄で止まったら、エンジンを止めて通知の購読をやめる
      Task { await self?.tearDown(attempt) }
    }
    // 開始の直後に起きた変化を取りこぼさないよう、エンジンを始める前に購読する
    let configurationObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
    ) { [weak self] _ in
      Task {
        await self?.tearDown(
          attempt, reason: .interrupted(MacRecordingInterruptions.configurationChange))
      }
    }
    let sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: nil
    ) { [weak self] _ in
      Task {
        await self?.tearDown(attempt, reason: .interrupted(MacRecordingInterruptions.willSleep))
      }
    }
    let active = ActiveRecording(
      attempt: attempt, engine: engine, resampler: resampler, pipeline: pipeline,
      configurationObserver: configurationObserver, sleepObserver: sleepObserver)

    // 倍率は録音を始める時点の値で決め、値としてコールバックに渡す（オーディオのスレッドからアクターを読まない）
    input.installTap(
      onBus: 0, bufferSize: Self.tapBufferSize, format: format,
      block: Self.tapBlock(
        gain: inputSensitivity.value.gain, resampler: resampler, pipeline: pipeline))
    engine.prepare()
    do {
      try engine.start()
    } catch {
      Self.release(active)
      throw .startFailed
    }
    return (active, recording)
  }

  /// 録音を片付ける。通知（構成変更・スリープ）と `stop()` はここで終え、上限到達・受け手の破棄で
  /// 終わった後の片付けもここで行う。
  private func tearDown(_ attempt: UInt64, reason: AudioRecordingEndReason = .finished) {
    guard case .recording(let active) = phase, active.attempt == attempt else { return }
    phase = .idle
    // 先にタップを外してエンジンを止め、届いた音声をすべて受け取ってから終える
    Self.release(active)
    // 変換器に残った音声も流して終える。上限到達・受け手の破棄ですでに終わっていれば受け入れない
    active.pipeline.append(active.resampler.flush())
    active.pipeline.end(reason)
  }

  /// 通知の購読をやめ、タップを外してエンジンを止める
  private static func release(_ active: ActiveRecording) {
    NotificationCenter.default.removeObserver(active.configurationObserver)
    NSWorkspace.shared.notificationCenter.removeObserver(active.sleepObserver)
    active.engine.inputNode.removeTap(onBus: 0)
    active.engine.stop()
  }

  /// 録音のコールバック。オーディオのスレッドで呼ばれるため、アクターに隔離しない。
  /// モノラルにした後・16kHz に変換する前に入力感度の倍率をかける（倍率 1 ならサンプルを変えない, REC-07）
  private nonisolated static func tapBlock(
    gain: Float, resampler: MonoResampler, pipeline: AudioRecordingPipeline
  ) -> AVAudioNodeTapBlock {
    { @Sendable buffer, _ in
      guard !pipeline.isEnded else { return }
      let channels = channelSamples(of: buffer)
      guard !channels.isEmpty else { return }
      let mono = AudioGain.apply(gain, to: AudioDownmix.mono(channels))
      pipeline.append(resampler.resample(mono))
    }
  }

  /// バッファのサンプルをチャンネルごとに取り出す。Float32 以外の形式なら空
  private nonisolated static func channelSamples(of buffer: AVAudioPCMBuffer) -> [[Float]] {
    guard let data = buffer.floatChannelData else { return [] }
    let frameCount = Int(buffer.frameLength)
    let channelCount = Int(buffer.format.channelCount)
    guard buffer.format.isInterleaved else {
      return (0..<channelCount).map {
        Array(UnsafeBufferPointer(start: data[$0], count: frameCount))
      }
    }
    let interleaved = UnsafeBufferPointer(start: data[0], count: frameCount * channelCount)
    return (0..<channelCount).map { channel in
      stride(from: channel, to: interleaved.count, by: channelCount).map { interleaved[$0] }
    }
  }
}
