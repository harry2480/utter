import SwiftUI

/// メニューバーのアイコン（#307）。録音中だけ `mic.fill` に変わる。色はメニューバーの標準のまま（テンプレート画像）。
/// VoiceOver でも録音中かが分かるよう、状態を値として読ませる
struct MenuBarIcon: View {
  let session: SessionCoordinator

  var body: some View {
    Image(systemName: MenuBarModel.menuBarIconName(session.phase))
      .accessibilityLabel("utter")
      .accessibilityValue(MenuBarModel.menuBarIconAccessibilityValue(session.phase))
  }
}
