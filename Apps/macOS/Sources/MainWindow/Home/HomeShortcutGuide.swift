import UtterCore

/// ホームの録音ショートカットの案内（WIN-04, REC-01, #328）。
///
/// いま登録している録音ショートカット（メニューと同じ `GlobalShortcutStatus`）から、カードに出す文字を作る。
/// 「変更する」は設定の「録音とショートカット」を開くだけで、ここでは割当を変えない
struct HomeShortcutGuide: Equatable, Sendable {
  /// ショートカットの表記（例：「⌃⌥K」）。割り当てていなければ「未設定」
  let shortcutText: String
  /// 使い方、または使えない理由
  let detail: String
  /// 押せば録音を始められる（登録できている）
  let isAvailable: Bool
  /// 設定を開くボタンの名前
  let actionTitle: String

  /// カードの名前
  static let title = "録音ショートカット"

  init(status: GlobalShortcutStatus) {
    switch status {
    case .unassigned:
      shortcutText = "未設定"
      detail = "ショートカットを割り当てると、どのアプリからでも押すだけで録音を始められます"
      isAvailable = false
      actionTitle = "設定する"
    case .active(let setting):
      shortcutText = ShortcutNotation.display(setting)
      detail = Self.usage(setting.mode)
      isAvailable = true
      actionTitle = "変更する"
    case .unavailable(let setting, let reason):
      shortcutText = ShortcutNotation.display(setting)
      detail = "使えません：\(GlobalShortcutStatusText.reasonText(reason))"
      isAvailable = false
      actionTitle = "変更する"
    }
  }

  private static func usage(_ mode: ShortcutTriggerMode) -> String {
    switch mode {
    case .toggle: "押すと録音を始め、もう一度押すと止めます"
    case .pushToTalk: "押している間だけ録音します"
    }
  }
}
