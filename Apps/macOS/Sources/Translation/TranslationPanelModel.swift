import Observation

/// 翻訳パネルに出す内容。パネルを開いたまま中身だけを差し替える
@MainActor
@Observable
final class TranslationPanelModel {
  var content: TranslationPanelContent?
  /// 「@」の状況の入力欄を出しているか（#442）。出している間の Esc はパネルを閉じず、入力をやめる
  var isEditingSituation = false

  /// Esc を押したとき。状況を打っている間は入力をやめて `true`、そうでなければ `false`（パネルを閉じる）
  func cancelSituationEditing() -> Bool {
    guard isEditingSituation else { return false }
    isEditingSituation = false
    return true
  }
}
