#if DEBUG
  import AppKit
  import SwiftUI

  /// 操作できるパネルの実機確認（#438, AC-19）。Debug ビルドに限り、起動引数で開く:
  /// `open utter.app --args -UtterDebugInteractivePanel YES`
  ///
  /// 起動の5秒後に、その時点で前面のアプリの選択範囲を読み、その近く（読めなければ画面の上中央）に入力欄のあるパネルを出す。
  /// 日本語入力の変換・確定、Esc で閉じる、変換中の Esc で閉じないこと、前面のアプリが切り替わらないことを確かめる。
  /// 打った文字はどこにも保存・送信しない
  @MainActor
  enum InteractivePanelProbe {
    private static var panel: InteractivePanel?

    static func showIfRequested() {
      let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
      let value = (arguments["UtterDebugInteractivePanel"] as? String)?.lowercased() ?? ""
      guard ["yes", "true", "1"].contains(value) else { return }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(5))
        show()
      }
    }

    private static func show() {
      let target = AccessibilityInsertionTarget()
      let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
      let anchor = target.recordTarget()
        .flatMap { target.selectionBounds(of: $0) }
        .map {
          FloatingPanelPlacement.appKitRect(
            fromAccessibility: $0, primaryScreenHeight: primaryHeight)
        }
      let panel = InteractivePanel(title: "utter — パネルの確認")
      panel.onClose = { Self.panel = nil }
      panel.present(ProbeView(anchorFound: anchor != nil), anchor: anchor)
      Self.panel = panel
    }
  }

  private struct ProbeView: View {
    let anchorFound: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        Text("パネルの確認（開発用）").font(.headline)
        Text(anchorFound ? "選択範囲の近くに出しました" : "選択範囲を読めないため、画面の上中央に出しました")
          .font(.caption).foregroundStyle(.secondary)
        TextField("日本語で入力して変換・確定してください", text: $text, axis: .vertical)
          .textFieldStyle(.roundedBorder)
          .focused($focused)
        Text("Esc で閉じます（変換中の Esc は変換の取り消し）").font(.caption).foregroundStyle(.secondary)
      }
      .padding(16)
      .frame(width: 400)
      .onAppear { focused = true }
    }
  }
#endif
