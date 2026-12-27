import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// ホーム・録音中・結果の画面に出す表示の値（#201）。
struct RecordingScreenDisplayTests {
  private func settings(engine: RefinementEngine, consented: Bool) -> AppSettings {
    var consent = ConsentState()
    if consented {
      consent.grant(.transmission(.textRefinement(.claude)))
    }
    return AppSettings(refinementEngine: engine, consentState: consent)
  }

  // MARK: 整形先

  @Test(
    "AC-06, TXT-01: クラウド AI を選び同意していれば整形先を Claude にして「文字を送信」と示し、Local Basic・未同意・Raw では示さない",
    arguments: [
      (RefinementMode.natural, RefinementEngine.cloudAI, true, "Claude", true),
      (.natural, .localBasic, true, "Local Basic（端末内）", false),
      (.structured, .cloudAI, false, "Local Basic（Claude への送信に未同意）", false),
      (.raw, .cloudAI, true, "整えない", false),
    ])
  func localDestinationsDoNotSendText(
    mode: RefinementMode, engine: RefinementEngine, consented: Bool, name: String, sendsText: Bool
  ) {
    let destination = ProcessingDestination(
      refinementFor: mode, settings: settings(engine: engine, consented: consented))

    #expect(destination.name == name)
    #expect(destination.sendsText == sendsText)
  }

  // MARK: 残り時間

  @Test(
    "iOS-IPC-02: 結果が消えるまでの残り時間を分に切り上げて出す",
    arguments: [
      (2 * 24 * 60 * 60.0, nil),
      (600.0, "あと 10 分で消えます"),
      (61.0, "あと 2 分で消えます"),
      (30.0, "あと 1 分で消えます"),
      (0.0, "期限が切れました"),
      (-10.0, "期限が切れました"),
    ])
  func remainingMessage(seconds: TimeInterval, message: String?) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    #expect(
      ResultRemainingTime.message(until: now.addingTimeInterval(seconds), at: now) == message)
  }

  // MARK: 途中の文字

  @Test("ログの秘匿: 途中の文字の文字列表現とリフレクションに本文を出さない")
  func interimDoesNotExposeText() throws {
    var preview = TranscriptPreview()
    preview.apply(.partial("秘密の発話"))
    let interim = try #require(InterimTranscript(preview))

    #expect(!String(describing: interim).contains("秘密"))
    #expect(!String(reflecting: interim).contains("秘密"))
    #expect(Mirror(reflecting: interim).children.allSatisfy { !"\($0.value)".contains("秘密") })
  }
}
