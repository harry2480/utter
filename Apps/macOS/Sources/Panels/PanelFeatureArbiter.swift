/// 操作できるパネルを使う機能（翻訳・気軽に聞く, #438）
enum PanelFeature: Hashable, Sendable, CaseIterable {
  case translation
  case ask
}

/// 翻訳・気軽に聞くを、録音のセッション・Edit Mode・互いと1つずつにする調停（#438）。
///
/// 録音のセッションの開始の一時停止（`EditModeSessionGate.suspendIfIdle()`。本番は `SessionCoordinator`）を Edit Mode と共有する。
/// そのため、録音中・整形中・挿入中・起動時の復旧中・Edit Mode の進行中は始めず、翻訳・聞くの間は録音も Edit Mode も始まらない。
/// 翻訳と聞くも同時には動かない（一方の間はもう一方を始めない）。
@MainActor
final class PanelFeatureArbiter {
  /// 始められなかった理由
  enum Denial: Hashable, Sendable {
    /// 録音のセッション・Edit Mode・起動時の復旧のいずれかが進行中
    case sessionBusy
    /// もう一方の機能（または同じ機能）のパネルが開いている
    case featureActive(PanelFeature)
  }

  private let gate: any EditModeSessionGate
  /// 進行中の機能
  private(set) var active: PanelFeature?

  init(gate: any EditModeSessionGate) {
    self.gate = gate
  }

  /// 機能を始める。始めたら `nil`、始められなければ理由を返す。始めたら、終わったときに必ず `end(_:)` を呼ぶ
  func begin(_ feature: PanelFeature) -> Denial? {
    if let active { return .featureActive(active) }
    guard gate.suspendIfIdle() else { return .sessionBusy }
    active = feature
    return nil
  }

  /// 機能を終える。進行中でない機能なら何もしない（二重に呼んでも録音の再開を重ねない）
  func end(_ feature: PanelFeature) {
    guard active == feature else { return }
    active = nil
    gate.resume()
  }
}
