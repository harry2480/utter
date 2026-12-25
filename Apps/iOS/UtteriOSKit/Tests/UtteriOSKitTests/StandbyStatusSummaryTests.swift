import Testing
import UtterPersistence

@testable import UtteriOSKit

struct StandbyStatusSummaryTests {
  private static let phases: [StandbyHostState.Phase] = [
    .off, .standby, .recording, .processing, .done, .failed,
  ]
  private static let flags = [false, true]

  private static let offIntro =
    "オンにすると、ほかのアプリでキーボードのマイクから話せます。何もしないまま 15 分で終わります。"
  private static let idle = "マイクは止めています。キーボードのマイクを押すまで、音は拾いません。"

  private func summary(
    standingBy: Bool, phase: StandbyHostState.Phase, startFailed: Bool = false,
    endedByAudioLoss: Bool = false, isStarting: Bool = false, isRecording: Bool = false,
    failure: StandbyFailure? = nil, detached: Bool = false
  ) -> StandbyStatusSummary {
    StandbyStatusSummary(
      isStandingBy: standingBy, isStarting: isStarting, startFailed: startFailed,
      endedByAudioLoss: endedByAudioLoss, isRecording: isRecording, hostPhase: phase,
      failure: failure, isRecordingDetached: detached, idleTimeoutMinutes: 15,
      maxCaptureMinutes: 10)
  }

  /// 待機していないときに出すはずの1行。押せない理由（始める途中・録音中）を知らせより先に出す
  private static func expectedWhenOff(
    phase: StandbyHostState.Phase, startFailed: Bool, endedByAudioLoss: Bool, isStarting: Bool,
    isRecording: Bool
  ) -> String {
    if isStarting { return "待機を始めています…" }
    if isRecording { return "このアプリで録音・処理している間は、待機を始められません。" }
    if startFailed { return "待機を始められませんでした。マイクを使えない状態です。" }
    if endedByAudioLoss, phase == .off {
      return "電話などの後にマイクを取り戻せなかったため、待機を終えました。"
    }
    return offIntro
  }

  @Test(
    "iOS-04: 待機していないときは、全状態で押せない理由を知らせより先に出し、オフの確認を出さない",
    arguments: phases)
  func notStandingBy(phase: StandbyHostState.Phase) {
    for startFailed in Self.flags {
      for endedByAudioLoss in Self.flags {
        for isStarting in Self.flags {
          for isRecording in Self.flags {
            let value = summary(
              standingBy: false, phase: phase, startFailed: startFailed,
              endedByAudioLoss: endedByAudioLoss, isStarting: isStarting,
              isRecording: isRecording)
            #expect(
              value.text
                == Self.expectedWhenOff(
                  phase: phase, startFailed: startFailed, endedByAudioLoss: endedByAudioLoss,
                  isStarting: isStarting, isRecording: isRecording))
            #expect(!value.confirmsBeforeEnding)
          }
        }
      }
    }
  }

  @Test(
    "iOS-04: 待機中は、始められなかった知らせや本体アプリの録音によらず、待機の状態を出す",
    arguments: phases)
  func standingByIgnoresStartFlags(phase: StandbyHostState.Phase) {
    let base = summary(standingBy: true, phase: phase)
    for startFailed in Self.flags {
      for endedByAudioLoss in Self.flags {
        for isStarting in Self.flags {
          for isRecording in Self.flags {
            let value = summary(
              standingBy: true, phase: phase, startFailed: startFailed,
              endedByAudioLoss: endedByAudioLoss, isStarting: isStarting,
              isRecording: isRecording)
            #expect(value.text == base.text)
            #expect(value.confirmsBeforeEnding == (phase == .recording))
          }
        }
      }
    }
  }

  @Test("iOS-04: 待機中の各フェーズの1行")
  func standingByPhases() {
    #expect(summary(standingBy: true, phase: .off).text == Self.idle)
    #expect(summary(standingBy: true, phase: .standby).text == Self.idle)
    #expect(
      summary(standingBy: true, phase: .recording).text
        == "キーボードの操作で録音の途中です。終わると、また待機に戻ります。")
    #expect(
      summary(standingBy: true, phase: .recording, detached: true).text
        == "キーボードが閉じた後も録音を続けています。キーボードに戻ってマイクを押すと止まります。最大10分で捨てます。")
    #expect(
      summary(standingBy: true, phase: .processing).text
        == "文字にして、文章を整えています。終わると、また待機に戻ります。")
    #expect(
      summary(standingBy: true, phase: .done).text
        == "結果をキーボードへ渡しました。入力欄を確かめてください。")
  }

  @Test("iOS-04: 失敗したときは理由と、もう一度話せることを1行で出す")
  func failedShowsRetry() {
    #expect(
      summary(standingBy: true, phase: .failed, failure: .noSpeech).text
        == "話した内容を認識できませんでした。キーボードのマイクで、もう一度話せます。")
    #expect(
      summary(standingBy: true, phase: .failed).text
        == "録音は入っていません。もう一度、キーボードのマイクで話せます。")
  }

  @Test("iOS-04: 確かめている間に録音が上限・割り込みなどで終わったら、確かめる対象がなくなる（確認を閉じる）")
  func confirmationEndsWhenRecordingEnds() {
    #expect(summary(standingBy: true, phase: .recording).confirmsBeforeEnding)
    for failure in [StandbyFailure.captureLimitExceeded, .interrupted, .keyboardDismissed] {
      let failed = summary(standingBy: true, phase: .failed, failure: failure)
      #expect(!failed.confirmsBeforeEnding)
    }
    #expect(!summary(standingBy: true, phase: .processing).confirmsBeforeEnding)
    #expect(!summary(standingBy: false, phase: .off).confirmsBeforeEnding)
  }

  @Test("iOS-04: オフにしたとき確かめるのは録音中だけ。処理中の結果は保存されるため確かめない")
  func confirmsOnlyWhileRecording() {
    #expect(summary(standingBy: true, phase: .recording).confirmsBeforeEnding)
    #expect(summary(standingBy: true, phase: .recording, detached: true).confirmsBeforeEnding)
    #expect(!summary(standingBy: true, phase: .processing).confirmsBeforeEnding)
    #expect(!summary(standingBy: true, phase: .done).confirmsBeforeEnding)
    #expect(!summary(standingBy: true, phase: .standby).confirmsBeforeEnding)
  }
}
