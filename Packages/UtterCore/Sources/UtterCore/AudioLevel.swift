import Foundation

/// 音量の計算（REC-03, #201, #308）。録音中の波形（`AudioLevelHistory`）と HUD のレベルメーター（`HUDInputLevel`）が使う。
///
/// サンプルの二乗平均平方根（RMS）を dBFS にし、`floorDecibels`〜0 dB を 0〜1 に写す。音声のサンプルは持たない。
public enum AudioLevel {
  /// 無音とみなす音量（dBFS）。これより小さい音は 0 にする
  public static let floorDecibels: Double = -50

  /// -1.0〜1.0 のモノラル PCM サンプルの音量を、`floorDecibels`〜0 dB を 0〜1 に写した値で返す（0〜1 に収めない）。
  /// 空・無音なら `nil`。非有限のサンプルは無音として数える
  public static func ratio(of samples: [Float]) -> Double? {
    guard !samples.isEmpty else { return nil }
    var sum = 0.0
    for sample in samples where sample.isFinite {
      let value = Double(sample)
      sum += value * value
    }
    let rms = (sum / Double(samples.count)).squareRoot()
    guard rms > 0 else { return nil }
    let decibels = 20 * log10(rms)
    return (decibels - floorDecibels) / -floorDecibels
  }
}
