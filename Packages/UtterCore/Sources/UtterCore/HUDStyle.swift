/// HUD の見た目（REC-03, #311）。
///
/// 標準はコンパクト（#310, #327）。途中の文字を見たい人は詳細を選ぶと、波形・状態・処理の4段階・
/// Realtime Preview の確定済みと暫定の認識テキスト（AC-03）・チップを1枚のカードにまとめて出す。
public enum HUDStyle: String, Codable, Hashable, Sendable, CaseIterable {
  /// 波形と経過時間・状態のカプセル（既定）
  case compact
  /// 状態・途中の文字・チップなどを1枚にまとめた詳細なカード
  case detailed
}
