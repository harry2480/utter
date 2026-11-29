import Foundation
import Testing

@testable import UtterCore

/// 録音中の音量の波形（#201）。音量の値だけを持ち、音声は持たない。
struct AudioLevelHistoryTests {
  @Test("#201: 無音・空のチャンクの音量は 0")
  func silenceIsZero() {
    #expect(AudioLevelHistory.level(of: []) == 0)
    #expect(AudioLevelHistory.level(of: Array(repeating: 0, count: 1_600)) == 0)
  }

  @Test("#201: 最大の音量のチャンクは 1")
  func fullScaleIsOne() {
    #expect(AudioLevelHistory.level(of: Array(repeating: 1, count: 1_600)) == 1)
    #expect(AudioLevelHistory.level(of: Array(repeating: -1, count: 1_600)) == 1)
  }

  @Test("#201: 大きい音ほど音量が大きく、-50 dB より小さい音は 0 にする")
  func louderIsHigher() {
    let quiet = AudioLevelHistory.level(of: Array(repeating: 0.01, count: 1_600))
    let loud = AudioLevelHistory.level(of: Array(repeating: 0.3, count: 1_600))
    let belowFloor = AudioLevelHistory.level(of: Array(repeating: 0.001, count: 1_600))

    #expect(quiet > 0)
    #expect(loud > quiet)
    #expect(loud < 1)
    #expect(belowFloor == 0)
  }

  @Test("#201: 非有限のサンプルは無音として数える")
  func nonFiniteSamplesAreSilent() {
    #expect(AudioLevelHistory.level(of: [.nan, .infinity, 0]) == 0)
  }

  @Test("#201: 上限を超えたら古い音量から捨てる")
  func dropsOldestBeyondCapacity() {
    var history = AudioLevelHistory(capacity: 3)
    for level: Float in [0.1, 0.2, 0.3, 0.4] {
      history.append(level)
    }

    #expect(history.levels == [0.2, 0.3, 0.4])
  }

  @Test("#201: 範囲外の音量は 0〜1 に収め、非有限の値は 0 にする")
  func clampsLevels() {
    var history = AudioLevelHistory()
    history.append(-0.5)
    history.append(1.5)
    history.append(.nan)

    #expect(history.levels == [0, 1, 0])
  }

  // MARK: - 共通の計算（#308）

  /// 共通化する前の `HUDInputLevel(samples:)` の計算（段階が変わらないことを確かめるための写し）
  private static func barsBeforeSharing(_ samples: [Float]) -> Int {
    guard !samples.isEmpty else { return 0 }
    var sum = 0.0
    for sample in samples where sample.isFinite {
      sum += Double(sample) * Double(sample)
    }
    let rms = (sum / Double(samples.count)).squareRoot()
    guard rms > 0 else { return 0 }
    let ratio = (20 * log10(rms) + 50) / 50
    guard ratio > 0 else { return 0 }
    return min(max(Int((ratio * 5).rounded(.up)), 0), 5)
  }

  @Test("#308: HUD のレベルメーターの段階（0〜5）は、共通化する前と同じ")
  func inputLevelBarsAreUnchanged() {
    var amplitudes: [Float] = [0, 0.000_1, 0.003_162, 0.003_163, 1, -1]
    // 10^(-2.6) 〜 1 を細かく刻み、段階の境目（-50 dB = 10^(-2.5) を含む）の前後も含める
    for step in 0...2_000 {
      amplitudes.append(Float(pow(10, -2.6 + 2.6 * Double(step) / 2_000)))
    }
    for amplitude in amplitudes {
      let samples = Array(repeating: amplitude, count: 160)
      #expect(HUDInputLevel(samples: samples).bars == Self.barsBeforeSharing(samples))
    }
    #expect(HUDInputLevel(samples: []).bars == 0)
    #expect(HUDInputLevel(samples: [.nan, .infinity]).bars == 0)
    for samples: [Float] in [[.nan, 1], [2, -2], [.greatestFiniteMagnitude]] {
      #expect(HUDInputLevel(samples: samples).bars == Self.barsBeforeSharing(samples))
    }
  }

  @Test("#308: 1 を超える振幅は、Float の二乗があふれる極端な値も含めて音量 1 にする")
  func overRangeIsOne() {
    #expect(AudioLevelHistory.level(of: [2, -2]) == 1)
    #expect(AudioLevelHistory.level(of: [1e20]) == 1)
    #expect(AudioLevelHistory.level(of: [.greatestFiniteMagnitude]) == 1)
    #expect(AudioLevelHistory.level(of: [.nan, 1]) > 0)
  }

  @Test("#308: 共通の計算は、空・無音で nil、最大の音で 1、-50 dB で 0 を返す")
  func sharedRatio() throws {
    #expect(AudioLevel.ratio(of: []) == nil)
    #expect(AudioLevel.ratio(of: [0, 0]) == nil)
    #expect(AudioLevel.ratio(of: [1, -1]) == 1)
    let floor = try #require(AudioLevel.ratio(of: [Float(pow(10, -2.5))]))
    #expect(abs(floor) < 1e-6)
  }
}
