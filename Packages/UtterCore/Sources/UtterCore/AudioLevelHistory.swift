import Foundation

/// 録音中に出す音量の波形（#201）。iOS の録音画面が使い、macOS の HUD でも使えるよう UtterCore に置く（#308）。
///
/// チャンクごとの音量（0〜1）だけを、新しいものから決まった数だけ持つ。音声のサンプルは持たず、
/// 保存・送信もしない。値型なので、利用側は `@MainActor` などに隔離して保持する。
public struct AudioLevelHistory: Hashable, Sendable {
  /// 持つ音量の数の既定値（100ms のチャンクで約 5 秒分）
  public static let defaultCapacity = 48
  /// 持つ音量の数の上限（1 以上）
  public let capacity: Int
  /// 音量（0〜1）。古い順
  public private(set) var levels: [Float] = []

  public init(capacity: Int = AudioLevelHistory.defaultCapacity) {
    self.capacity = max(1, capacity)
  }

  /// 音量を足す。上限を超えたら古いものから捨てる。範囲外は 0〜1 に収め、非有限の値は 0 にする
  public mutating func append(_ level: Float) {
    levels.append(level.isFinite ? min(max(level, 0), 1) : 0)
    if levels.count > capacity {
      levels.removeFirst(levels.count - capacity)
    }
  }

  /// チャンクの音量。サンプル（-1.0〜1.0）の二乗平均平方根を dBFS にし、-50〜0 dB を 0〜1 に写す（`AudioLevel.ratio(of:)`）。
  /// 空・無音は 0。非有限のサンプルは無音として数える。1 を超える振幅（PCM の範囲外）は 1 に収める
  /// （#308 で計算を Double にしたため、Float の二乗があふれる極端な値も 0 ではなく 1 になる）
  public static func level(of samples: [Float]) -> Float {
    level(ratio: AudioLevel.ratio(of: samples))
  }

  /// `AudioLevel.ratio(of:)` で求めた値から音量を作る（同じチャンクの音量を何度も計算しないため）
  static func level(ratio: Double?) -> Float {
    guard let ratio, ratio.isFinite else { return 0 }
    return Float(min(max(ratio, 0), 1))
  }
}
