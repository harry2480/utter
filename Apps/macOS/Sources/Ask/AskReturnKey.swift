import AppKit

/// 入力欄（`AskQuestionTextView`）で Enter を押したときにすること。改行・送る・入力欄の既定の扱いを、付いた修飾キーから選ぶ（TRN-13・TRN-16）
enum AskReturnKey: Equatable {
  case newline
  case submit
  /// 入力欄の既定の扱いに任せる
  case passThrough

  /// 改行のキーを先に見る。`extraSubmit` は設定によらず送る修飾キー（翻訳ウィンドウの ⌘Enter・⌃Enter）
  static func action(
    modifiers: NSEvent.ModifierFlags, newline: NSEvent.ModifierFlags,
    submit: NSEvent.ModifierFlags, extraSubmit: [NSEvent.ModifierFlags]
  ) -> AskReturnKey {
    let relevant = modifiers.intersection([.command, .option, .control, .shift])
    if relevant == newline { return .newline }
    if relevant == submit || extraSubmit.contains(relevant) { return .submit }
    return .passThrough
  }
}
