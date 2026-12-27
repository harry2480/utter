import Testing

@testable import UtterCore

struct SessionConfigurationTests {
  @Test("REC-05: 0以下の最大録音時間は拒否する", arguments: [Duration.zero, .seconds(-1)])
  func rejectsNonPositiveMaxRecordingDuration(_ duration: Duration) {
    #expect(throws: SessionConfigurationError.nonPositiveMaxRecordingDuration) {
      try SessionConfiguration(maxRecordingDuration: duration)
    }
  }
}
