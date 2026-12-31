import Testing

@testable import UtterSpeech

struct StubAudioRecorderTests {
  @Test("REC-04: 前の録音を指定した停止は、後から始まった録音を止めない")
  func stopsOnlySpecifiedRecording() async throws {
    let recorder = StubAudioRecorder()
    let first = try await recorder.start(buffer: AudioStreamBuffer())
    await recorder.stop()
    let second = try await recorder.start(buffer: AudioStreamBuffer())

    await recorder.stop(recordingID: first.id)
    #expect(recorder.isRecording)

    await recorder.stop(recordingID: second.id)
    #expect(!recorder.isRecording)
  }
}
