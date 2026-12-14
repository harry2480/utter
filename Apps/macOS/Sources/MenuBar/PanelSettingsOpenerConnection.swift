import SwiftUI

/// 翻訳パネルの「設定を開く」を、ウィンドウを開ける画面につなぐ（#441）。
///
/// メニューバーのアイコンはアプリの間ずっと出ているため、ここに付けて `PanelSettingsOpener` に開き方を渡す。
/// 同意は同意の画面、API キー・費用は本体ウィンドウの「整形の実行先と費用」、翻訳の調整パネルの「その他の設定」は翻訳タブを開く。
struct PanelSettingsOpenerConnection: ViewModifier {
  let opener: PanelSettingsOpener
  let navigation: MainWindowNavigation
  let settingsNavigation: SettingsNavigation
  @Environment(\.openWindow) private var openWindow

  func body(content: Content) -> some View {
    content.onAppear {
      opener.handler = { [openWindow, navigation, settingsNavigation] destination in
        switch destination {
        case .consent:
          openWindow(id: ConsentSettingsScene.windowID)
        case .apiKey, .cloudCost:
          navigation.showSettings(.refinement, in: settingsNavigation)
          openWindow(id: MainWindowScene.windowID)
        case .translation:
          navigation.showSettings(.translation, in: settingsNavigation)
          openWindow(id: MainWindowScene.windowID)
        }
        bringToFront()
      }
    }
  }
}
