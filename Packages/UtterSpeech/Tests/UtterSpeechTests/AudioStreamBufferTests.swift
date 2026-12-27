import Testing
import UtterSpeech

struct AudioStreamBufferTests {
  @Test("REC-05: 0以下の上限は1バイト以上に修正")
  func nonPositiveMaxBytesAdjusted() {
    #expect(AudioStreamBuffer(maxBytes: 0).maxBytes >= 1)
    #expect(AudioStreamBuffer(maxBytes: -100).maxBytes >= 1)
  }
}
