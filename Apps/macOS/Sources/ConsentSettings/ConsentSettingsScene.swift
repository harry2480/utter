import SwiftUI
import UtterCore
import UtterPersistence

/// クラウド送信の同意の画面（AC-06）。
///
/// 整形の送信（Claude・ChatGPT を送信先ごとに別の行）に加え、Edit Mode（AC-14）の選択テキストの送信と、クラウド STT（#188）の音声の送信の同意を、
/// 整形とは別の行で同意・撤回できるようにする。
struct ConsentSettingsScene: Scene {
  static let windowID = "consentSettings"

  @State private var model: ConsentSettingsModel

  /// - Parameter store: 設定の保存先。整形・Edit Mode の送信（`AppComposition`）と同じものを渡す。
  ///   撤回の保存が同意の写し（`AppSettingsStore.consentMirror`）に届き、送る直前の確認に反映される（#347）
  init(store: AppSettingsStore) {
    _model = State(
      initialValue: ConsentSettingsModel(
        controller: ConsentSettingsController(
          store: store,
          additionalScopes: ConsentScreenState.macOSScopes)))
  }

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
