/// 録音の入力感度（REC-07）。小さい声でも入力しやすくするため、録音したサンプルに倍率をかける。
///
/// 録音を始める時点の設定を使い、録音の途中では変えない。倍率は `AudioGain` でかけ、[-1, 1] を超える分は
/// ソフトリミッターで丸める。上げると周りの雑音も同じ倍率で大きくなる。
/// 保存値は rawValue で、知らない値・読めない値は既定の標準に倒す（版を上げずに足せる）
public enum InputSensitivity: String, Codable, Hashable, Sendable, CaseIterable {
  /// 1倍（既定）。サンプルを変えない
  case standard
  /// 2倍（約 +6 dB）
  case high
  /// 4倍（約 +12 dB）
  case maximum

  /// サンプルにかける倍率
  public var gain: Float {
    switch self {
    case .standard: 1
    case .high: 2
    case .maximum: 4
    }
  }
}
