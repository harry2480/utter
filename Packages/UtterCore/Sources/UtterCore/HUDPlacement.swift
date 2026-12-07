/// HUD を出す場所（REC-03）。
///
/// チャット・メール・ターミナルは入力欄が画面の下にあり、下に出すと挿入した文字と重なるため、既定は上（メニューバーの下）。
/// どれも表示を始めるときにマウスポインターのある画面を使う。
public enum HUDPlacement: String, Codable, Hashable, Sendable, CaseIterable {
  /// 画面の上中央（メニューバーの下）。内容が増えると下へ伸びる（既定）
  case top
  /// 画面の下中央（Dock の上）。内容が増えると上へ伸びる
  case bottom
  /// 画面の右下の隅。内容が増えると上へ伸びる
  case bottomTrailing
}

/// HUD の大きさ（REC-03）。コンパクトの幅だけを変え、詳細のカードの幅は変えない
public enum HUDSize: String, Codable, Hashable, Sendable, CaseIterable {
  /// 幅 240pt（既定）
  case small
  /// 幅 300pt
  case standard
}
