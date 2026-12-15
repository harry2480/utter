import AppKit
import SwiftUI

/// メニューバーのメニューのパネル（`MenuBarExtra` の `.window`）を閉じる。
///
/// `.window` 形式のメニューは、項目を押しても NSMenu のようには閉じない。画面を開いた後もメニューが前に残るため、
/// 項目の操作を終えたら `closeMenuBarPanel()` で閉じる。パネルのウインドウは `AppMenu` に置いた `MenuBarPanelReader` で覚える
@MainActor
enum MenuBarPanel {
  /// 覚えているメニューのパネル。閉じた後も同じウインドウを開き直すため、弱い参照で持つ
  static weak var window: NSWindow?
}

/// メニューのパネルを閉じる。開いていなければ何もしない
@MainActor
func closeMenuBarPanel() {
  guard let window = MenuBarPanel.window, window.isVisible else { return }
  window.orderOut(nil)
}

/// 置いたビューが入っているウインドウを、メニューのパネルとして覚える
struct MenuBarPanelReader: NSViewRepresentable {
  func makeNSView(context: Context) -> ReaderView { ReaderView() }
  func updateNSView(_ nsView: ReaderView, context: Context) {}

  final class ReaderView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let window { MenuBarPanel.window = window }
    }
  }
}
