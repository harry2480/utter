import Foundation
import UtterPersistence

/// ホームの待機のトグルの下に出す1行と、トグルをオフにしたときに確かめるか（iOS-04）。
///
/// 画面（SwiftUI）から状態だけを受け取り、文言と判断を返す。画面の部品は持たない
public struct StandbyStatusSummary: Hashable, Sendable {
  /// 待機している（状態機械が `.off` でない）
  public var isStandingBy: Bool
  /// 待機を始める途中
  public var isStarting: Bool
  /// 待機を始められなかった（オーディオセッションを確保できなかった）
  public var startFailed: Bool
  /// 割り込みの後などに待機のオーディオを取り戻せず、待機を終えた
  public var endedByAudioLoss: Bool
  /// 本体アプリで録音中（または認識中）。このときは待機を始められない
  public var isRecording: Bool
  /// キーボードに知らせている状態
  public var hostPhase: StandbyHostState.Phase
  /// 直近で録音を捨てた・処理に失敗した理由
  public var failure: StandbyFailure?
  /// 録音中で、キーボードが離れている（閉じても録音を続ける設定のとき）
  public var isRecordingDetached: Bool
  /// 無操作で待機を終えるまでの時間（分）
  public var idleTimeoutMinutes: Int
  /// 閉じた後も続く録音の上限（分）
  public var maxCaptureMinutes: Int

  public init(
    isStandingBy: Bool, isStarting: Bool, startFailed: Bool, endedByAudioLoss: Bool,
    isRecording: Bool, hostPhase: StandbyHostState.Phase, failure: StandbyFailure?,
    isRecordingDetached: Bool, idleTimeoutMinutes: Int, maxCaptureMinutes: Int
  ) {
    self.isStandingBy = isStandingBy
    self.isStarting = isStarting
    self.startFailed = startFailed
    self.endedByAudioLoss = endedByAudioLoss
    self.isRecording = isRecording
    self.hostPhase = hostPhase
    self.failure = failure
    self.isRecordingDetached = isRecordingDetached
    self.idleTimeoutMinutes = idleTimeoutMinutes
    self.maxCaptureMinutes = maxCaptureMinutes
  }

  /// トグルをオフにしたとき、録音を捨ててよいか確かめるか。
  ///
  /// 待機を終えて捨てるのは録音中の録音だけで、止めた後（認識・整形中）の結果は共有結果に保存される
  /// （`StandbySessionMachine.endStandby(at:)`）。そのため処理中は確かめずに終える
  public var confirmsBeforeEnding: Bool {
    isStandingBy && hostPhase == .recording
  }

  /// トグルの下の1行。待機していないときは、押せない理由（始める途中・本体アプリで録音中）を知らせより先に出す
  public var text: String {
    guard isStandingBy else {
      if isStarting { return "待機を始めています…" }
      if isRecording { return "このアプリで録音・処理している間は、待機を始められません。" }
      if startFailed { return "待機を始められませんでした。マイクを使えない状態です。" }
      if endedByAudioLoss, hostPhase == .off {
        return "電話などの後にマイクを取り戻せなかったため、待機を終えました。"
      }
      return "オンにすると、ほかのアプリでキーボードのマイクから話せます。何もしないまま \(idleTimeoutMinutes) 分で終わります。"
    }
    switch hostPhase {
    case .off, .standby:
      return "マイクは止めています。キーボードのマイクを押すまで、音は拾いません。"
    case .recording where isRecordingDetached:
      return "キーボードが閉じた後も録音を続けています。キーボードに戻ってマイクを押すと止まります。最大\(maxCaptureMinutes)分で捨てます。"
    case .recording:
      return "キーボードの操作で録音の途中です。終わると、また待機に戻ります。"
    case .processing:
      return "文字にして、文章を整えています。終わると、また待機に戻ります。"
    case .done:
      return "結果をキーボードへ渡しました。入力欄を確かめてください。"
    case .failed:
      guard let failure else { return "録音は入っていません。もう一度、キーボードのマイクで話せます。" }
      return Self.message(for: failure) + "キーボードのマイクで、もう一度話せます。"
    }
  }

  static func message(for failure: StandbyFailure) -> String {
    switch failure {
    case .keyboardDismissed: "キーボードが閉じられたため、録音を捨てました。"
    case .keyboardHeartbeatLost: "キーボードの反応が途絶えたため、録音を捨てました。"
    case .captureLimitExceeded: "録音の上限を超えたため、録音を捨てました。"
    case .interrupted: "着信などで途切れたため、録音を捨てました。"
    case .supersededBySession: "別の録音が始まったため、前の録音を捨てました。"
    case .standbyEnded: "待機を終えたため、録音を捨てました。"
    case .deviceLocked: "画面がロックされたため、録音を捨てました。"
    case .noSpeech: "話した内容を認識できませんでした。"
    case .processingFailed: "文字にできませんでした。"
    case .refinementNotConfigured: "Claude の設定（同意・API キー・予算の単価表など）が足りないため、整えていません。"
    case .refinementFailed: "Claude で整えられなかったため、入力していません。"
    case .revisionFailed: "Claude で直せなかったため、直す前の文章のままにしました。"
    case .revisionTargetMissing: "直す文章が見つかりませんでした。"
    case .composeUnavailable: "「話して文章を作る」を使えない（同意・API キー）ため、録音しませんでした。"
    }
  }
}
