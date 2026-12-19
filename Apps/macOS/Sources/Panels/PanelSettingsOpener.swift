/// 翻訳・気軽に聞くのパネルから、設定・同意の画面を開く口（#441）。
///
/// パネルは AppKit のウィンドウで、SwiftUI のウィンドウを開く操作（`openWindow`）を持たない。
/// アプリの間ずっと出ている画面（メニューバーのアイコン）が `handler` をつなぎ、パネルはここを呼ぶ。
/// つながる前に呼ばれたら何もしない。
@MainActor
final class PanelSettingsOpener {
  var handler: ((PanelSettingsDestination) -> Void)?

  func open(_ destination: PanelSettingsDestination) {
    handler?(destination)
  }
}

/// 翻訳・気軽に聞くのパネルから開く設定
enum PanelSettingsDestination: Hashable, Sendable {
  /// 送信の同意の画面
  case consent
  /// Claude API キーの設定
  case apiKey
  /// 整形の実行先と費用（予算・単価表・モデル名）
  case cloudCost
  /// 設定画面の翻訳タブ（翻訳ウィンドウの調整パネルの「その他の設定」, TRN-16）
  case translation
}
