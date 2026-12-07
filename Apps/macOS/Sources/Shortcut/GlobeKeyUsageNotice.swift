import AppKit
import SwiftUI
import UtterCore

/// 録音ショートカットが Fn 単独のときに出す、🌐キーのシステムの動作の注意（REC-02）。
///
/// 設定画面（`RecordingShortcutRow`）と初回セットアップ（`ShortcutStepSection`）で共有する。条件と文言は
/// `GlobeKeyUsage.warning(for:recordingShortcut:)` が決め、ここは設定を読み直すことと、見た目を呼び出し側に任せることだけを持つ。
/// システム設定で変えて戻ってきたとき（アプリが前面に戻ったとき）に読み直す
struct GlobeKeyUsageNotice<Content: View>: View {
  /// 録音ショートカット（保存前の画面の値を含む）
  let recordingShortcut: KeyCombination?
  /// 注意の文言の見た目
  @ViewBuilder let content: (String) -> Content
  /// 🌐キーの動作。最初から読んでおき、読めない（`nil`）ときの文言を一瞬出さない
  @State private var usage = GlobeKeyUsage.current()

  var body: some View {
    // 注意が要らないときは何も置かない（Form の中で空の行を作らない）
    Group {
      if let warning = GlobeKeyUsage.warning(for: usage, recordingShortcut: recordingShortcut) {
        content(warning)
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in usage = GlobeKeyUsage.current() }
  }
}
