import Foundation

/// 状態と通知のほかに、HUD に出す進行中のセッションの情報（REC-03, REC-05）。
///
/// `HUDController` がセッションごとに集めて `HUDPresentation` に渡す。発話本文・音声・API キーは持たない。
public struct HUDSessionInfo: Hashable, Sendable {
  /// 録音開始時に決めた音声認識の種別。クラウドへ音声を送る間の送信先の表示に使う
  public var speechRecognition: HUDSpeechRecognitionKind
  /// 録音の経過時間と最大録音時間。録音中だけ持つ
  public var recordingTime: HUDRecordingTime?
  /// 入力音量。録音中に録音のチャンクから求めた値
  public var inputLevel: HUDInputLevel?
  /// 録音中の音量の履歴（波形用, #309）。音量の値だけを持ち、音声・本文は持たない
  public var levelHistory: AudioLevelHistory?
  /// クラウド整形の送信先。整形中に送ると決めたときだけ持つ
  public var refinementDestination: CloudAIProviderKind?

  public init(
    speechRecognition: HUDSpeechRecognitionKind = .local,
    recordingTime: HUDRecordingTime? = nil,
    inputLevel: HUDInputLevel? = nil,
    levelHistory: AudioLevelHistory? = nil,
    refinementDestination: CloudAIProviderKind? = nil
  ) {
    self.speechRecognition = speechRecognition
    self.recordingTime = recordingTime
    self.inputLevel = inputLevel
    self.levelHistory = levelHistory
    self.refinementDestination = refinementDestination
  }
}

/// 音声認識の種別。
public enum HUDSpeechRecognitionKind: Hashable, Sendable, CaseIterable {
  /// この Mac の中で認識する（STT Worker）
  case local
  /// クラウド STT（#188）。録音を止めた後に音声を送る
  case cloud
}

/// 録音の経過時間と最大録音時間（REC-05）。
public struct HUDRecordingTime: Hashable, Sendable {
  /// 録音を始めてからの時間。0 から `limit` までに収める
  public let elapsed: Duration
  /// 最大録音時間。分からなければ `nil`
  public let limit: Duration?

  public init(elapsed: Duration, limit: Duration?) {
    var elapsed = max(elapsed, .zero)
    if let limit, elapsed > limit {
      elapsed = limit
    }
    self.elapsed = elapsed
    self.limit = limit
  }

  /// 表示する文言（例: `0:07`）。秒未満は切り捨てる。最大録音時間は出さない（達したときは通知で知らせる, REC-05）
  public var text: String {
    Self.minutesAndSeconds(elapsed)
  }

  private static func minutesAndSeconds(_ duration: Duration) -> String {
    let seconds = max(duration.components.seconds, 0)
    let remainder = seconds % 60
    return "\(seconds / 60):\(remainder < 10 ? "0" : "")\(remainder)"
  }
}

/// 録音中の入力音量（REC-03）。レベルメーターの点灯する本数だけを持つ。
///
/// 録音のチャンクのサンプルからその場で求め、サンプルは保持・送信しない。
public struct HUDInputLevel: Hashable, Sendable {
  /// レベルメーターの本数
  public static let barCount = 5
  /// 点灯する本数（0〜`barCount`）
  public let bars: Int

  public init(bars: Int) {
    self.bars = min(max(bars, 0), Self.barCount)
  }

  /// -1.0〜1.0 のモノラル PCM サンプルの実効値（RMS）から求める（`AudioLevel.ratio(of:)`）。空・無音・
  /// `AudioLevel.floorDecibels` 以下なら0本で、それを超えると1本目から点灯する
  public init(samples: [Float]) {
    self.init(ratio: AudioLevel.ratio(of: samples))
  }

  /// `AudioLevel.ratio(of:)` で求めた値から作る（同じチャンクの音量を何度も計算しないため）
  init(ratio: Double?) {
    guard let ratio, ratio > 0 else {
      self.init(bars: 0)
      return
    }
    self.init(bars: Int((ratio * Double(Self.barCount)).rounded(.up)))
  }
}

/// 処理の4段階（REC-03）。HUD は処理中にどこにいるかを出す。
public enum HUDProcessingStage: Hashable, Sendable, CaseIterable {
  case recording
  case recognition
  case refinement
  case insertion

  /// 段階の名前
  public var label: String {
    switch self {
    case .recording: "録音"
    case .recognition: "認識"
    case .refinement: "整形"
    case .insertion: "挿入"
    }
  }
}
