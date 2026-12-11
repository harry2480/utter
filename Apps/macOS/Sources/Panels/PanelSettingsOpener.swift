/// 翻訳・気軽に聞くのパネルから、設定・同意の画面を開く口（#441）。
///
/// パネルは AppKit のウィンドウで、SwiftUI のウィンドウを開く操作（`openWindow`）を持たない。
/// アプリの間ずっと出ている画面（メニューバーのアイコン）が `handler` をつなぎ、パネルはここを呼ぶ。
/// つながる前に呼ばれたら何もしない。
@MainActor
final class PanelSettingsOpener {
  var handler: ((TranslationSettingsDestination) -> Void)?

  func open(_ destination: TranslationSettingsDestination) {
    handler?(destination)
  }
}
