import Observation
import UtterText

/// 翻訳ウィンドウに出す内容。ウィンドウを開いたまま中身だけを差し替える
@MainActor
@Observable
final class TranslationPanelModel {
  /// 出している翻訳。`nil` は翻訳のない空の状態（下の入力欄に打てる状態, TRN-14）
  var content: TranslationPanelContent?
  /// 「@」の状況の入力欄を出しているか（#442）。出している間の Esc はウィンドウを閉じず、入力をやめる
  var isEditingSituation = false
  /// 下の入力欄にフォーカスがあるか（TRN-13）。打っている間は Tab・Enter・⌘C を訳案の操作に使わない
  var isComposing = false
  /// 左の履歴の一覧（TRN-12）
  var history = TranslationHistoryList()
  /// 今月の推定費用。出せなければ `nil`（出さない）
  var usageText: String?
  /// 空の状態で、次に打った文を訳す先
  var emptyTarget: TextLanguage = .japanese
  /// 下の入力欄にフォーカスを移す依頼の番号。空の状態にするたびに増やす
  var composeFocusRequest = 0

  /// Esc を押したとき。状況を打っている間は入力をやめて `true`、そうでなければ `false`（ウィンドウを閉じる）
  func cancelSituationEditing() -> Bool {
    guard isEditingSituation else { return false }
    isEditingSituation = false
    return true
  }

  /// ウィンドウを閉じたとき。中身を外す（訳案・履歴の見出しをウィンドウに残さない）
  func reset() {
    content = nil
    isEditingSituation = false
    isComposing = false
    history = TranslationHistoryList()
    usageText = nil
  }
}
