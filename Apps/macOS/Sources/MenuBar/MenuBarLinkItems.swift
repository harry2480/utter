import SwiftUI

/// メニューの「utter を開く」（#307）。本体ウィンドウを開き（開いていれば前に出し）、選んでいた画面のまま出す
struct OpenMainWindowMenuItem: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    // メニューはウインドウ形式で、ボタンにショートカットを付けても表示されないため、行の右に自分で出す
    Button {
      openWindow(id: MainWindowScene.windowID)
      bringToFront()
    } label: {
      HStack {
        Text("utter を開く")
        Spacer()
        Text("⌘O")
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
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
