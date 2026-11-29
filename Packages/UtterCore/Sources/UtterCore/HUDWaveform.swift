/// 録音中の HUD の波形（#310）。音量の履歴（`HUDPresentation.levels`）から、決まった本数のバーの高さを決める。
///
/// 本数を固定し、履歴が足りない間は古い側（左）を最小の高さで埋め、多ければ新しい側を残す。
/// パネルの大きさが履歴の長さで変わらないようにするため。新しい音量ほど右に並ぶ。
public struct HUDWaveform: Hashable, Sendable {
  /// バーの本数（仮置き。HUD のカプセルに収まる程度）
  public static let barCount = 40
  /// 無音のときのバーの高さ（最大の高さに対する割合）。無音でも波形の場所が分かるようにする
  public static let minimumHeight = 0.12

  /// 各バーの高さ（`minimumHeight`〜1、左が古い）。要素数は常に `barCount`
  public let heights: [Double]

  /// - Parameters:
  ///   - levels: 音量の履歴（0〜1、古い順）。範囲外の値は 0〜1 に丸め、有限でない値は 0 として扱う
  ///   - barCount: バーの本数。1 未満なら 1
  public init(levels: [Float], barCount: Int = HUDWaveform.barCount) {
    let count = max(barCount, 1)
    let recent = levels.suffix(count).map { level -> Double in
      let clamped = level.isFinite ? min(max(Double(level), 0), 1) : 0
      return Self.minimumHeight + (1 - Self.minimumHeight) * clamped
    }
    heights = Array(repeating: Self.minimumHeight, count: count - recent.count) + recent
  }
}

extension HUDPresentation {
  /// 録音中の波形。録音中だけ持つ（`levels` が `nil` なら `nil`）
  public var waveform: HUDWaveform? {
    levels.map { HUDWaveform(levels: $0) }
  }
}
