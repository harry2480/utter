import AppKit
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
  /// 調整パネル（TRN-16）の値。下の入力欄の Enter の動きにも使う
  var adjustOptions = TranslationAdjustOptions()
  /// 調整パネルを開いているか
  var isAdjustPanelOpen = false
  /// 設定画面へ移るためにウィンドウを閉じたときの、下の入力欄の打ちかけの文。次に開いたときに入力欄へ戻す。
  /// メモリにだけ置き、保存しない（閉じても中身を外さない唯一のもの）
  private(set) var draftKeptForSettings: String?

  /// 下の入力欄で、送る・改行するときの修飾キー（TRN-16）
  var composeKeys: TranslationComposeKeys {
    TranslationComposeKeys(sendsOnEnter: adjustOptions.sendsOnEnter)
  }

  /// Esc を押したとき。調整パネルを開いていれば閉じ、状況を打っている間は入力をやめて `true`、
  /// そうでなければ `false`（ウィンドウを閉じる）
  func cancelSituationEditing() -> Bool {
    if isAdjustPanelOpen {
      isAdjustPanelOpen = false
      return true
    }
    guard isEditingSituation else { return false }
    isEditingSituation = false
    return true
  }

  /// 設定画面へ移る前に、下の入力欄の打ちかけの文を預ける。入力欄が空なら、訳し終わっていない打った原文を預ける
  /// （訳している途中・予算などで断られたまま設定を直しに行っても、原文を打ち直さずに済むように）
  func keepDraftForSettings(_ draft: String) {
    draftKeptForSettings =
      draft.allSatisfy(\.isWhitespace) ? content?.sourceToKeepForSettings : draft
  }

  /// 預けた打ちかけの文を受け取る（ウィンドウを開いたとき）。受け取ったら手放す
  func takeKeptDraft() -> String? {
    defer { draftKeptForSettings = nil }
    return draftKeptForSettings
  }

  /// ウィンドウを閉じたとき。中身を外す（訳案・履歴の見出しをウィンドウに残さない）
  func reset() {
    content = nil
    isEditingSituation = false
    isComposing = false
    isAdjustPanelOpen = false
    history = TranslationHistoryList()
    usageText = nil
  }
}

/// 翻訳ウィンドウの下の入力欄の Enter の動き（TRN-13・16）。
/// 「Enter キーで送信」がオンなら Enter で送り Shift+Enter で改行、オフなら Enter で改行し Shift+Enter で送る
struct TranslationComposeKeys: Hashable, Sendable {
  /// 送る修飾キー（空なら Enter だけ）
  let submit: NSEvent.ModifierFlags
  /// 改行する修飾キー
  let newline: NSEvent.ModifierFlags

  init(sendsOnEnter: Bool) {
    submit = sendsOnEnter ? [] : .shift
    newline = sendsOnEnter ? .shift : []
  }

  /// 送るキーの表記（ボタンのヘルプ・案内に使う）
  var submitLabel: String { submit.isEmpty ? "Enter" : "Shift+Enter" }
  /// 改行するキーの表記
  var newlineLabel: String { newline.isEmpty ? "Enter" : "Shift+Enter" }

  func hash(into hasher: inout Hasher) {
    hasher.combine(submit.rawValue)
    hasher.combine(newline.rawValue)
  }
}
