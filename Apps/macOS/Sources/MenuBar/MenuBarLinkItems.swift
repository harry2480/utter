import SwiftUI

/// メニューバーのアイコン（#307）。録音中だけ `mic.fill` に変わる。色はメニューバーの標準のまま（テンプレート画像）
struct MenuBarIcon: View {
  let session: SessionCoordinator

  var body: some View {
    Image(systemName: MenuBarModel.menuBarIconName(session.phase))
      .accessibilityLabel("utter")
  }
}

/// メニューの「utter を開く」（#307）。本体ウィンドウを開き（開いていれば前に出し）、選んでいた画面のまま出す
struct OpenMainWindowMenuItem: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("utter を開く") {
      openWindow(id: MainWindowScene.windowID)
      bringToFront()
    }
    .keyboardShortcut("o")
  }
}

/// メニューの「View on GitHub」（#307）。既定のブラウザでリポジトリを開くだけで、アプリからは通信しない
struct GitHubMenuItem: View {
  @Environment(\.openURL) private var openURL

  var body: some View {
    if let url = MenuBarModel.repositoryURL {
      Button("View on GitHub") { openURL(url) }
    }
  }
}
