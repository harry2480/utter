import SwiftUI
import UtterCore
import UtterPersistence

/// クラウド送信の同意の画面（AC-06）。
///
/// 整形の送信（Claude・ChatGPT を送信先ごとに別の行）に加え、Edit Mode（AC-14）の選択テキストの送信と、クラウド STT（#188）の音声の送信の同意を、
/// 整形とは別の行で同意・撤回できるようにする。
struct ConsentSettingsScene: Scene {
  static let windowID = "consentSettings"

  /// 設定の「AIと料金」のスイッチと同じ状態
  let model: ConsentSettingsModel

  var body: some Scene {
    Window("クラウド送信の同意", id: Self.windowID) {
      ConsentSettingsView(model: model)
    }
    .windowResizability(.contentMinSize)
    // 起動時・前回の状態の復元で開かない（ログイン時はウィンドウを開かない, WIN-06）
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

/// メニューの「クラウド送信の同意…」
struct ConsentSettingsMenuItem: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("クラウド送信の同意…") {
      openWindow(id: ConsentSettingsScene.windowID)
      bringToFront()
    }
  }
}
