import SwiftUI
import UtterPersistence

/// 翻訳パネルの「設定を開く」を、ウィンドウを開ける画面につなぐ（#441）。
///
/// メニューバーのアイコンはアプリの間ずっと出ているため、ここに付けて `PanelSettingsOpener` に開き方を渡す。
/// 送信の許可は本体ウィンドウの「AIと料金」の許可のスイッチの場所、API キー・費用は「AIと料金」、翻訳の調整パネルの「その他の設定」は翻訳タブを開く。
struct PanelSettingsOpenerConnection: ViewModifier {
  let opener: PanelSettingsOpener
  let navigation: MainWindowNavigation
  let settingsNavigation: SettingsNavigation
  let usageStatistics: UsageStatisticsModel
  @Environment(\.openWindow) private var openWindow

  func body(content: Content) -> some View {
    content.onAppear {
      opener.handler = {
        [openWindow, navigation, settingsNavigation, usageStatistics] destination in
        switch destination {
        case .consent:
          navigation.showSettings(.ai, in: settingsNavigation)
          openWindow(id: MainWindowScene.windowID)
          Task {
            await settingsNavigation.showClaudeConsent {
              if usageStatistics.state == .loading { await usageStatistics.reload() }
            }
          }
        case .apiKey, .cloudCost:
          navigation.showSettings(.ai, in: settingsNavigation)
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
