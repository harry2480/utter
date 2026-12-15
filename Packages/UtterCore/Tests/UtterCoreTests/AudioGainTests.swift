import Foundation
import Testing

@testable import UtterCore

/// 入力感度の倍率とソフトリミッター（REC-07）。
struct AudioGainTests {
  @Test("REC-07: 入力感度は標準 1倍・高め 2倍・最大 4倍")
  func sensitivityGains() {
    #expect(InputSensitivity.standard.gain == 1)
    #expect(InputSensitivity.high.gain == 2)
    #expect(InputSensitivity.maximum.gain == 4)
    #expect(InputSensitivity.allCases == [.standard, .high, .maximum])
  }

  @Test("REC-07: 倍率 1 のときはサンプルを変えない（閾値を超える値・1 を超える値も）")
  func unityGainKeepsSamples() {
    let samples: [Float] = [0, 0.01, -0.3, 0.85, -0.99, 1, 1.5]
    #expect(AudioGain.apply(1, to: samples) == samples)
    #expect(AudioGain.apply(InputSensitivity.standard.gain, to: samples) == samples)
  }

  @Test("REC-07: 有限の正の値でない倍率ではサンプルを変えない")
  func invalidGainKeepsSamples() {
    let samples: [Float] = [0.1, -0.2]
    #expect(AudioGain.apply(0, to: samples) == samples)
    #expect(AudioGain.apply(-2, to: samples) == samples)
    #expect(AudioGain.apply(.infinity, to: samples) == samples)
    #expect(AudioGain.apply(.nan, to: samples) == samples)
  }

  @Test("REC-07: 閾値以下に収まる値は倍率をかけた値そのまま")
  func smallSamplesAreScaled() {
    let samples: [Float] = [0, 0.01, -0.05, 0.2, -0.2]
    #expect(AudioGain.apply(2, to: samples) == [0, 0.02, -0.1, 0.4, -0.4])
    #expect(AudioGain.apply(4, to: samples) == [0, 0.04, -0.2, 0.8, -0.8])
  }

  @Test("REC-07: 閾値を超えた分は丸め、どれだけ大きくても絶対値は 1 未満に収める")
  func largeSamplesStayBelowOne() {
    let samples: [Float] = [0.25, 0.5, 0.9, 1, -1, 10, -10, .infinity, -.infinity]
    for gain: Float in [2, 4, 1_000] {
      for value in AudioGain.apply(gain, to: samples) {
        #expect(abs(value) < 1)
      }
    }
    // 閾値を超えた値は、切らずに閾値と 1 の間へ丸める
    let limited = AudioGain.apply(4, to: [0.25])[0]
    #expect(limited > AudioGain.limiterThreshold)
    #expect(limited < 1)
  }

  @Test("REC-07: 大きい入力ほど大きい出力になる（丸めても順序を保つ）")
  func limiterIsMonotonic() {
    let inputs = stride(from: Float(0), through: 2, by: 0.05).map { $0 }
    let outputs = AudioGain.apply(4, to: inputs)
    for (lower, higher) in zip(outputs, outputs.dropFirst()) {
      #expect(lower <= higher)
    }
  }

  @Test("REC-07: 符号を保つ")
  func signIsPreserved() {
    let samples: [Float] = [0.1, -0.1, 0.6, -0.6, 3, -3]
    let amplified = AudioGain.apply(4, to: samples)
    for (input, output) in zip(samples, amplified) {
      #expect(input.sign == output.sign)
    }
    // 正と負で同じ大きさになる
    #expect(amplified[2] == -amplified[3])
    #expect(amplified[4] == -amplified[5])
  }

  @Test("REC-07: NaN のサンプルは無音にする")
  func nanBecomesSilence() {
    #expect(AudioGain.apply(2, to: [.nan]) == [0])
  }

  @Test("REC-07: 倍率をかけると小さい声の音量（HUD の波形）が上がる")
  func gainRaisesLevel() throws {
    let quiet = Array(repeating: Float(0.005), count: 1_600)
    let standard = try #require(AudioLevel.ratio(of: quiet))
    let maximum = try #require(AudioLevel.ratio(of: AudioGain.apply(4, to: quiet)))
    #expect(maximum > standard)
  }
}
