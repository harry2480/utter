import SwiftUI
import UtterPersistence

/// 翻訳パネルの「設定を開く」「アプリに戻る」を、ウィンドウを開ける画面につなぐ（#441）。
///
/// メニューバーのアイコンはアプリの間ずっと出ているため、ここに付けて `PanelSettingsOpener` に開き方を渡す。
/// 送信の許可は本体ウィンドウの「AIと料金」の許可のスイッチの場所、API キー・費用は「AIと料金」、翻訳の調整パネルの「その他の設定」は翻訳タブを開く。
struct PanelSettingsOpenerConnection: ViewModifier {
  let opener: PanelSettingsOpener
  let navigation: MainWindowNavigation
  let settingsNavigation: SettingsNavigation
  let settingsModel: SettingsModel
  let usageStatistics: UsageStatisticsModel
  @Environment(\.openWindow) private var openWindow

  func body(content: Content) -> some View {
    content.onAppear {
      opener.homeHandler = { [openWindow, navigation] in
        navigation.show(.home)
        openWindow(id: MainWindowScene.windowID)
        bringToFront()
      }
      opener.handler = {
        [openWindow, navigation, settingsNavigation, settingsModel, usageStatistics] destination in
        switch destination {
        case .consent:
          navigation.showSettings(.ai, in: settingsNavigation)
          openWindow(id: MainWindowScene.windowID)
          Task {
            await settingsNavigation.showClaudeConsent {
              // 料金と使用量は読み終えると背が伸びるため、送った位置がずれないよう先に読んでおく。
              // 開いた画面の読み込みと重なると、先に始めたほうの結果は捨てられるため、読み終えるまで繰り返す
              while settingsModel.cost == .loading { await settingsModel.refreshCost() }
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
