import Testing
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 「使用量」タブの文字数の推移と過去30日の合計（AI-08, #298）
@MainActor
struct DailyCharacterCountsModelTests {
  @Test("記録しない設定と、読めなかったときを区別する")
  func notRecordingAndFailure() async {
    struct ReadFailure: Error {}
    let notRecording = DailyCharacterCountsModel { .notRecording }
    await notRecording.reload()
    #expect(notRecording.state == .notRecording)

    let failing = DailyCharacterCountsModel { throw ReadFailure() }
    await failing.reload()
    #expect(failing.state == .failed)
  }
}
