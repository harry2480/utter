/// 翻訳・気軽に聞くのパネルから、設定・本体ウィンドウのホームを開く口（#441）。
///
/// パネルは AppKit のウィンドウで、SwiftUI のウィンドウを開く操作（`openWindow`）を持たない。
/// アプリの間ずっと出ている画面（メニューバーのアイコン）が `handler` をつなぎ、パネルはここを呼ぶ。
/// つながる前に呼ばれたら何もしない。
@MainActor
final class PanelSettingsOpener {
  var handler: ((PanelSettingsDestination) -> Void)?

  /// 本体ウィンドウのホームを開く（翻訳ウィンドウの「アプリに戻る」, TRN-14）
  var homeHandler: (() -> Void)?

  func open(_ destination: PanelSettingsDestination) {
    handler?(destination)
  }

  func openHome() {
    homeHandler?()
  }
}

/// 翻訳・気軽に聞くのパネルから開く設定
enum PanelSettingsDestination: Hashable, Sendable {
  /// 送信の許可（「AIと料金」の「Claude へ送ってよいもの」）
  case consent
  /// Claude API キーの設定
  case apiKey
  /// AIと料金（予算・単価表・モデル名）
  case cloudCost
  /// 設定画面の翻訳タブ（翻訳ウィンドウの調整パネルの「その他の設定」, TRN-16）
  case translation
}
