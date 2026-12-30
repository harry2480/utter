import AppKit
import SwiftUI

/// メニューバーのメニュー（ウインドウ形式）。
///
/// 上に今の状態と録音ショートカット、中に文体と整形の実行先、下に「utter を開く」「設定…」「その他」「再起動」「終了」を並べる。
/// たまにしか使わない項目（辞書・履歴・同意・初回セットアップ・アップデート・GitHub）は「その他」のサブメニューにまとめる。
/// Edit Mode の行は、ショートカットを割り当てたときだけ出す。項目は機能のディレクトリに置き、ここには1機能1行で並べるだけにする。
///
/// 文字は見出し・注記・ショートカットの表示も含めて標準の文字色（`.primary`）で書く。灰色（`.secondary`）はメニューの暗い背景で読みにくいため使わない。
/// 使えない操作が薄くなるのは、標準のボタンの表示のまま。アプリの濃い青（`UtterTheme.accent`）は暗い背景で読めないため、
/// メニューには付けない（選択中の表示はシステムのアクセントカラー）。
///
/// メニューのパネル（`MenuBarExtra` の `.window`）は、中身の理想の高さに合わせて開く。`ScrollView` には理想の高さが
/// ないため、`ViewThatFits` で中身が上限を超えたときに `ScrollView` へ切り替えると、パネルの高さが 0 近くに潰れて
/// 何も見えなくなる（項目が増えて 600pt を超えた後に起きた）。そのため常に `ScrollView` に入れ、中身の高さを測って
/// 画面に収まる高さ（`AppMenuLayout.panelHeight`）を明示する。
struct AppMenu: View {
  /// 測った中身の高さ。測る前は画面に収まる最大の高さで開く
  @State private var contentHeight: CGFloat?

  var body: some View {
    ScrollView {
      content
        .onGeometryChange(for: CGFloat.self) { proxy in
          proxy.size.height
        } action: { height in
          contentHeight = height
        }
    }
    .scrollBounceBehavior(.basedOnSize)
    // 項目を押した後に閉じるため、パネルのウインドウを覚える（`closeMenuBarPanel()`）
    .background(MenuBarPanelReader())
    .frame(width: 340)
    .frame(
      height: AppMenuLayout.panelHeight(
        contentHeight: contentHeight,
        screenVisibleHeight: NSScreen.main?.visibleFrame.height)
    )
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: 14) {
      // 状態と録音の操作。1機能1行で、関係する機能の近くに足す
      VStack(alignment: .leading, spacing: 4) {
        SessionStatusMenuItem()
          .font(.headline)
        ShortcutStatusMenuItem()
          .font(.caption)
          .foregroundStyle(.primary)
      }
      SessionMenuItems()
      Divider()
      MenuBarSwitchItems()
      Divider()
      VStack(alignment: .leading, spacing: 2) {
        OpenMainWindowMenuItem()
        EditModeMenuItems()
        TranslationMenuItems()
        AskMenuItems()
        SettingsMenuItem()
        OtherMenuItems()
        RelaunchMenuItem()
        QuitMenuItem()
      }
      .buttonStyle(MenuRowButtonStyle())
    }
    .padding(16)
    .frame(width: 340)
  }
}

/// メニューの「その他」。たまにしか使わない項目をサブメニューにまとめる
private struct OtherMenuItems: View {
  var body: some View {
    Menu {
      DictionaryEditorMenuItem()
      InputHistoryMenuItem()
      ConsentSettingsMenuItem()
      PermissionOnboardingMenuItem()
      SoftwareUpdateMenuItem()
      GitHubMenuItem()
    } label: {
      HStack {
        Text("その他")
          .foregroundStyle(.primary)
        Spacer()
        Image(systemName: "chevron.right")
          .foregroundStyle(.primary)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .padding(.horizontal, 6)
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
  }
}

/// メニュー下部の操作の行。幅いっぱいを押せる
private struct MenuRowButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(.primary)
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .padding(.horizontal, 6)
      .background(
        configuration.isPressed ? Color.primary.opacity(0.1) : Color.clear,
        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
      )
      .contentShape(Rectangle())
  }
}

/// 機能の画面を開いた後に呼ぶ。メニューから開いたときはメニューを閉じ、Dock に出ないアプリのため、開いた画面を前面に出す
@MainActor
func bringToFront() {
  closeMenuBarPanel()
  NSApplication.shared.activate()
}

/// アプリの再起動。録音中・処理中と Edit Mode の間は、話した内容を失わないよう押せない
/// （Edit Mode の間も録音のセッションは待機中のままのため、別に見る）
private struct RelaunchMenuItem: View {
  @Environment(AppComposition.self) private var composition

  var body: some View {
    Button("utter を再起動") {
      AppRelauncher.relaunch()
    }
    .disabled(composition.session.phase != .idle || composition.editMode.phase != .idle)
  }
}

/// アプリの終了
private struct QuitMenuItem: View {
  var body: some View {
    Button("utter を終了") {
      NSApplication.shared.terminate(nil)
    }
    .keyboardShortcut("q")
  }
}

/// メニューの「設定…」。本体ウィンドウの「設定」を開く（#325）
private struct SettingsMenuItem: View {
  @Environment(MainWindowNavigation.self) private var navigation
  @Environment(SettingsNavigation.self) private var settingsNavigation

  var body: some View {
    OpenSettingsButton(navigation: navigation, settingsNavigation: settingsNavigation)
  }
}
