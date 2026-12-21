import AppKit

/// 入力欄（`AskQuestionTextView`）で Enter を押したときにすること。改行・送る・入力欄の既定の扱いを、付いた修飾キーから選ぶ（TRN-13・TRN-16）
enum AskReturnKey: Equatable {
  case newline
  case submit
  /// 入力欄の既定の扱いに任せる
  case passThrough

  /// 改行のキーを先に見る。`extraSubmit` は設定によらず送る修飾キー（翻訳ウィンドウの ⌘Enter・⌃Enter）、
  /// `extraNewline` は `newline` のほかに改行する修飾キー（翻訳ウィンドウの Enter で改行する設定の Shift+Enter）。
  /// 改行を入れない入力欄（`allowsNewline` が `false`）では改行のキーを見ず、送るキーだけを見る
  /// （改行の修飾キーと同じ ⌘Enter を送るキーにしていても送る）
  static func action(
    modifiers: NSEvent.ModifierFlags, newline: NSEvent.ModifierFlags,
    submit: NSEvent.ModifierFlags, extraSubmit: [NSEvent.ModifierFlags],
    extraNewline: [NSEvent.ModifierFlags] = [], allowsNewline: Bool = true
  ) -> AskReturnKey {
    let relevant = modifiers.intersection([.command, .option, .control, .shift])
    if allowsNewline, relevant == newline || extraNewline.contains(relevant) { return .newline }
    if relevant == submit || extraSubmit.contains(relevant) { return .submit }
    return .passThrough
  }
}
