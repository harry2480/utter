import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

/// 鳴らした効果音と、鳴らした時点で録音中だったかを記録する
@MainActor
final class StubSessionSoundPlayer: SessionSoundPlaying {
  private(set) var played: [SessionSound] = []
  /// `stopAll()` を呼ばれた回数
  private(set) var stopAllCount = 0
  /// 鳴らした時点で録音側が録音中だったか（`played` と同じ順）
  private(set) var recordingWhenPlayed: [Bool] = []
  var isRecording: @MainActor () -> Bool = { false }

  func play(_ sound: SessionSound) {
    played.append(sound)
    recordingWhenPlayed.append(isRecording())
  }

  func stopAll() {
    stopAllCount += 1
  }
}

/// 録音の開始・停止・キャンセルの効果音（REC-03）。録音・認識・挿入・HUD・効果音は Stub に置き換える。
@MainActor
struct SessionSoundTests {
  let clock = ManualClock()
  let presenter = StubHUDPresenter()
  let hudScheduler = StubScheduler()
  let deadlineScheduler = StubScheduler()
  let inserter = StubSessionInserter()
  let retention = StubAudioRetention()
  let sounds = StubSessionSoundPlayer()
  let hud: HUDController
  private let suite: TestDefaults

  init() throws {
    suite = try TestDefaults()
    let clock = clock
    hud = HUDController(presenter: presenter, scheduler: hudScheduler, now: { clock.now })
  }

  private func coordinator(
    recorder: StubAudioRecorder,
    recognizer: (any SpeechRecognizer)? = StubSpeechRecognizer(steps: [.confirmed("こんにちは")]),
    configuration: SessionConfiguration = SessionConfiguration(),
    playsSounds: Bool = true,
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() }
  ) -> SessionCoordinator {
    let clock = clock
    sounds.isRecording = { recorder.isRecording }
    let store = AppSettingsStore(defaults: suite.defaults)
    let database = try? UtterDatabase.inMemory()
    return SessionCoordinator(
      configuration: configuration,
      recorder: recorder,
      recognizer: recognizer,
      refiner: SessionRefinementPipeline(
        settingsStore: store, apiKeyStore: StubAPIKeyStore(),
        database: {
          guard let database else { throw CancellationError() }
          return database
        }),
      sounds: sounds,
      playsSounds: playsSounds,
      inserter: inserter,
      hud: hud,
      deadlineScheduler: deadlineScheduler,
      audioRetention: retention,
      sensitivePolicy: sensitivePolicy,
      now: { clock.now })
  }

  @Test("REC-03: 録音を始めたら開始の音、止めたら録音を閉じてから停止の音を鳴らし、挿入完了では鳴らさない")
  func playsStartAndStop() async {
    let recorder = StubAudioRecorder()
    let session = coordinator(recorder: recorder)

    session.toggle()
    // 開始の音はマイクを開く前に鳴らす
    #expect(sounds.played == [.start])
    #expect(sounds.recordingWhenPlayed == [false])
    #expect(await feedUntilReceived(recorder, retention: retention))

    session.toggle()
    #expect(await eventually { sounds.played == [.start, .stop] })
    // 停止の音は録音を閉じてから鳴らす（録音に入らないように）
    #expect(sounds.recordingWhenPlayed == [false, false])
    #expect(await eventually { session.phase == .idle })
    #expect(inserter.inserted.count == 1)
    #expect(sounds.played == [.start, .stop])
  }

  @Test("REC-03, REC-05: 最大録音時間で止めたときも停止の音を鳴らす")
  func playsStopAtMaxDuration() async throws {
    let recorder = StubAudioRecorder()
    let session = coordinator(
      recorder: recorder,
      configuration: try SessionConfiguration(maxRecordingDuration: .seconds(10)))

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    clock.advance(by: .seconds(10))
    deadlineScheduler.fire()
    #expect(await eventually { sounds.played == [.start, .stop] })
    #expect(sounds.recordingWhenPlayed == [false, false])
    #expect(await eventually { session.phase == .idle })
  }

  @Test("REC-03: 録音中にキャンセルしたら、停止の音ではなくキャンセルの音を録音を閉じてから鳴らす")
  func playsCancelWhileRecording() async {
    let recorder = StubAudioRecorder()
    let session = coordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.cancel()
    #expect(session.phase == .idle)
    #expect(await eventually { sounds.played == [.start, .cancel] })
    #expect(sounds.recordingWhenPlayed == [false, false])
  }

  @Test("REC-03: 認識中にキャンセルしたら、停止の音の後にキャンセルの音を鳴らす")
  func playsCancelWhileRecognizing() async {
    let recorder = StubAudioRecorder()
    let recognizer = ScriptedSpeechRecognizer()
    let session = coordinator(recorder: recorder, recognizer: recognizer)

    session.toggle()
    #expect(await waitUntilRecognitionStarted(recognizer, recorder: recorder))
    session.toggle()
    #expect(session.phase == .recognizing)
    #expect(await eventually { sounds.played == [.start, .stop] })

    session.cancel()
    #expect(await eventually { sounds.played == [.start, .stop, .cancel] })
  }

  @Test("REC-03: 音声認識が設定されていない・機密入力で録音を始めないときは鳴らさない")
  func silentWhenRecordingDoesNotStart() async {
    let noRecognizer = coordinator(recorder: StubAudioRecorder(), recognizer: nil)
    noRecognizer.toggle()
    #expect(noRecognizer.phase == .error(.recognition))
    noRecognizer.cancel()

    inserter.sensitiveContext = SensitiveInputContext(
      secureField: .on, secureEventInput: .off, app: "com.example.editor")
    let sensitive = coordinator(recorder: StubAudioRecorder())
    sensitive.toggle()
    #expect(sensitive.phase == .idle)

    // 遅れて鳴る音も含めて、鳴っていないことを確かめる
    #expect(await stays { sounds.played.isEmpty })
  }

  @Test("REC-03: 失敗の表示を閉じたキャンセルでは鳴らさない")
  func silentWhenDismissingFailure() async {
    let session = coordinator(recorder: StubAudioRecorder(), recognizer: nil)
    session.toggle()
    #expect(session.phase == .error(.recognition))
    session.cancel()
    #expect(session.phase == .idle)
    #expect(await stays { sounds.played.isEmpty })
  }

  @Test("REC-03, REC-05: 割り込み・音声バッファの上限で止まったときも停止の音を鳴らす")
  func playsStopOnInterruptionAndBufferLimit() async throws {
    let recorder = StubAudioRecorder()
    let recognizer = ScriptedSpeechRecognizer()
    let session = coordinator(recorder: recorder, recognizer: recognizer)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention, samples: 3_200))
    recorder.interrupt(.audioRouteChanged(.inputDeviceLost))
    #expect(await eventually { session.phase == .recognizing })
    #expect(await eventually { sounds.played == [.start, .stop] })
    recognizer.send(.completed("途中まで"), to: 0)
    #expect(await eventually { session.phase == .idle })

    // バッファは最大録音時間 + 1秒（2秒分）
    let limitedRecorder = StubAudioRecorder()
    let limitedRecognizer = ScriptedSpeechRecognizer()
    let limited = coordinator(
      recorder: limitedRecorder, recognizer: limitedRecognizer,
      configuration: try SessionConfiguration(maxRecordingDuration: .seconds(1)))
    limited.toggle()
    #expect(await waitUntilRecognitionStarted(limitedRecognizer, recorder: limitedRecorder))
    limitedRecorder.feed([Float](repeating: 0.1, count: 16_000 * 3))
    #expect(await eventually { limited.phase == .recognizing })
    #expect(await eventually { sounds.played == [.start, .stop, .start, .stop] })
    #expect(!sounds.recordingWhenPlayed.contains(true))
    limitedRecognizer.send(.completed("上限まで"), to: 0)
    #expect(await eventually { limited.phase == .idle })
  }

  @Test("REC-03: 録音中に認識が失敗したら、停止の音を鳴らさずに失敗を表示する")
  func silentWhenRecognitionFailsWhileRecording() async {
    let recorder = StubAudioRecorder()
    let recognizer = ScriptedSpeechRecognizer()
    let session = coordinator(recorder: recorder, recognizer: recognizer)

    session.toggle()
    #expect(await waitUntilRecognitionStarted(recognizer, recorder: recorder))
    recognizer.send(.failed(.engineFailed), to: 0)
    #expect(await eventually { session.phase == .error(.recognition) })
    #expect(await stays { sounds.played == [.start] })
  }

  @Test("REC-03: キャンセル直後に次の録音を始めたら、前のキャンセルの音を鳴らさず、開始の音だけを鳴らす")
  func restartRightAfterCancelSkipsCancelSound() async {
    let recorder = StubAudioRecorder()
    let session = coordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.cancel()
    session.toggle()
    #expect(session.phase == .recording)
    #expect(await eventually { recorder.isRecording })
    #expect(await stays { sounds.played == [.start, .start] })
    session.cancel()
    #expect(await eventually { sounds.played == [.start, .start, .cancel] })
  }

  @Test("REC-03: 効果音をオフにしていれば鳴らさない")
  func silentWhenDisabled() async {
    let recorder = StubAudioRecorder()
    let session = coordinator(recorder: recorder, playsSounds: false)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.toggle()
    #expect(await eventually { session.phase == .idle })
    session.toggle()
    #expect(await eventually { recorder.isRecording })
    session.cancel()
    #expect(await eventually { !recorder.isRecording })
    #expect(await stays { sounds.played.isEmpty })
    // オフでも、録音を始めるたびに前のセッションの鳴っている音を止める
    #expect(sounds.stopAllCount == 2)
  }

  @Test("REC-03: マイクの使用許可を待つ間に利用者が止めたら、音声がなくても停止の音を鳴らす")
  func playsStopWhenStoppedBeforeMicrophoneOpens() async {
    let microphone = GatedMicrophoneAccess()
    let recorder = StubAudioRecorder(microphone: microphone)
    let session = coordinator(recorder: recorder)

    session.toggle()
    #expect(await eventually { microphone.isAsking })
    session.toggle()
    #expect(session.phase == .recognizing)
    microphone.answer(true)
    #expect(await eventually { session.phase == .idle })
    #expect(await stays { sounds.played == [.start, .stop] })
  }

  @Test("REC-03, 7章: 使用許可を待つ間に入力先が機密入力へ変わって録音をやめたら、開始の音の後に停止の音を鳴らさない")
  func silentStopWhenSuppressedWhileWaiting() async {
    let microphone = GatedMicrophoneAccess()
    let recorder = StubAudioRecorder(microphone: microphone)
    let session = coordinator(recorder: recorder)

    session.toggle()
    #expect(await eventually { microphone.isAsking })
    inserter.sensitiveContext = SensitiveInputContext(
      secureField: .on, secureEventInput: .off, app: "com.example.editor")
    microphone.answer(true)
    #expect(await eventually { session.phase == .idle })
    #expect(await stays { sounds.played == [.start] })
  }

  @Test("REC-03: 設定で変えた効果音のオン・オフは次のセッションから使い、録音中のセッションは変えない")
  func settingAppliesToNextSession() async {
    let recorder = StubAudioRecorder()
    let session = coordinator(recorder: recorder)

    session.toggle()
    #expect(await feedUntilReceived(recorder, retention: retention))
    session.useSettings(SessionSettings(playsSounds: false))
    session.cancel()
    #expect(await eventually { sounds.played == [.start, .cancel] })

    session.toggle()
    #expect(await eventually { recorder.isRecording })
    session.cancel()
    #expect(await eventually { !recorder.isRecording })
    #expect(await stays { sounds.played == [.start, .cancel] })
  }
}
