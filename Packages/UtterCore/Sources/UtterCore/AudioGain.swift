import Foundation

/// 録音のサンプルに倍率をかける（REC-07, 入力感度）。音声のサンプルは持たず、受け取った配列から新しい配列を返す。
///
/// 倍率をかけた値の絶対値が `limiterThreshold` を超えた分は、tanh で丸めるソフトリミッターで 1 未満に収める。
/// 単純に [-1, 1] で切ると波形の頭が平らになって音が割れるため、閾値から上をなめらかに圧縮する:
///
///     |y| ≤ t のとき  y
///     |y| > t のとき  sign(y) · (t + (1 − t) · tanh((|y| − t) / (1 − t)))
///
/// 閾値の前後で値と傾き（1）がつながり、どれだけ大きくても絶対値は 1 を超えない。符号は保つ。
/// 倍率が 1 のとき（既定の標準）はサンプルを変えない（リミッターもかけない）。
public enum AudioGain {
  /// ソフトリミッターがかかり始める絶対値（仮置き。実機で割れ方を確かめて決める）
  public static let limiterThreshold: Float = 0.8

  /// -1.0〜1.0 のモノラル PCM サンプルに倍率をかけ、ソフトリミッターで 1 未満に収めて返す。
  ///
  /// 倍率が 1、または有限の正の値でなければ、サンプルをそのまま返す。非有限のサンプル（NaN）は無音（0）にする
  public static func apply(_ gain: Float, to samples: [Float]) -> [Float] {
    guard gain != 1, gain.isFinite, gain > 0 else { return samples }
    return samples.map { limit($0 * gain) }
  }

  /// ソフトリミッター。絶対値が `limiterThreshold` 以下ならそのまま、超えた分を tanh で丸める
  static func limit(_ value: Float) -> Float {
    guard !value.isNaN else { return 0 }
    let magnitude = abs(value)
    let threshold = limiterThreshold
    guard magnitude > threshold else { return value }
    let headroom = 1 - threshold
    let limited = threshold + headroom * tanh((magnitude - threshold) / headroom)
    // Float の丸めで 1 ちょうどになることがあるため、1 未満の最大の値に抑える
    let bounded = min(limited, Float(1).nextDown)
    return value < 0 ? -bounded : bounded
  }
}
