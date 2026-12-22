import AppKit
import SwiftUI

/// 「録音とショートカット」タブの「起動」カード（WIN-06）。
/// トグルを押すとすぐに登録・解除し、下の「保存」とは別に扱う
struct LaunchAtLoginSection: View {
  let model: LaunchAtLoginSettingsModel

  var body: some View {
    SettingsCardSection(title: "起動") {
      UtterToggleRow(
        title: "ログイン時に開く",
        detail:
          "Mac にログインしたときに utter をメニューバーに常駐させます。初回セットアップの途中と、復旧できる録音があるときを除き、ウィンドウは開きません。切り替えるとすぐに反映します。",
        isOn: Binding(get: { model.isOn }, set: { model.setEnabled($0) }))
      if model.needsApproval {
        UtterCardDivider()
        UtterSettingRow(
          title: "ログイン時に開くには、システム設定で許可が必要です",
          detail: "システム設定 > 一般 > ログイン項目で、utter を許可してください。"
        ) {
          Button("システム設定を開く") { model.openSystemSettings() }
        }
      }
      if let failure = model.failure {
        SettingsErrorText(failure.message)
      }
    }
    .onAppear { model.refresh() }
    // システム設定で変えて戻ってきたときに合わせる
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in model.refresh() }
  }
}
