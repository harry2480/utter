/// 録音中・認識中・整形中の HUD を出す場所（REC-03）。
///
/// 挿入中と、入力完了・失敗・通知など、セッションを終えた後に残す表示は、この設定によらず上（メニューバーの下）に出す
/// （`placement(for:)`）。チャット・メール・ターミナルは入力欄が画面の下にあり、入れた文字と重ならないようにするため。
/// 録音中・認識中・整形中は文字がまだ入っていないため、下や右下の隅も選べる。既定は、途中で場所が動かない上。
/// どれも表示を始めるときにマウスポインターのある画面を使う。
public enum HUDPlacement: String, Codable, Hashable, Sendable, CaseIterable {
  /// 画面の上中央（メニューバーの下）。内容が増えると下へ伸びる（既定）
  case top
  /// 画面の下中央（Dock の上）。内容が増えると上へ伸びる
  case bottom
  /// 画面の右下の隅。内容が増えると上へ伸びる
  case bottomTrailing

  /// 表示に合わせた場所。文字を入れている間（挿入中）と、セッションを終えた後に残す表示（入力完了・失敗・通知）は上、
  /// 録音中・認識中・整形中はこの設定の場所
  public func placement(for presentation: HUDPresentation) -> HUDPlacement {
    switch presentation.indicator {
    case .completed, .failure, .notice: .top
    case .processing where presentation.stage == .insertion: .top
    case .recording, .processing: self
    }
  }
}

/// HUD の大きさ（REC-03）。コンパクトの幅だけを変え、詳細のカードの幅は変えない
public enum HUDSize: String, Codable, Hashable, Sendable, CaseIterable {
  /// 幅 240pt（既定）
  case small
  /// 幅 300pt
  case standard
}
