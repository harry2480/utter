/// 本体ウィンドウの「辞書」画面で切り替える一覧（TXT-03, #314）
enum DictionaryScreenSection: String, CaseIterable, Identifiable, Sendable {
  /// 辞書語（表記を保持する語）
  case terms
  /// 置換ルール（読み・誤変換 → 表記）
  case rules

  var id: Self { self }

  /// 切り替えに出す名前
  var title: String {
    switch self {
    case .terms: "辞書"
    case .rules: "置換"
    }
  }

  /// 一覧の説明。辞書語は整形に渡り、置換は端末の中で行う（CTX-03）
  var summary: String {
    switch self {
    case .terms:
      "固有名詞や専門用語など、表記を保ちたい語を登録します。辞書語は整形に渡り、クラウド整形（Claude / ChatGPT）を使うときは、スタイル区分と一緒に送ります。パスワードなどの秘密情報は登録しないでください"
    case .rules:
      "聞き取りや変換の誤りを、決まった表記に置き換えます。置換はこの Mac の中で行い、ルールはクラウドへ送りません"
    }
  }

  /// 一覧が空のときの案内
  var emptyMessage: String {
    switch self {
    case .terms: "辞書語はまだありません"
    case .rules: "置換ルールはまだありません"
    }
  }
}

/// 「辞書」画面の入力欄と編集中の行（#314）。
///
/// 辞書の中身の編集・検証・保存は `DictionaryEditorModel` が持ち、ここは画面の入力だけを持つ。
/// 行は位置で指すため、行を削除したら編集中の位置をずらす
struct DictionaryScreenForm: Equatable, Sendable {
  var section: DictionaryScreenSection = .terms

  var termInput = ""
  /// 編集中の辞書語の位置。追加のときは `nil`
  private(set) var editingTermIndex: Int?

  var patternInput = ""
  var replacementInput = ""
  var ignoresCaseInput = false
  /// 編集中の置換ルールの位置。追加のときは `nil`
  private(set) var editingRuleIndex: Int?

  /// 辞書語の編集を始める。入力欄に今の値を入れる
  mutating func editTerm(at index: Int, spelling: String) {
    editingTermIndex = index
    termInput = spelling
  }

  /// 辞書語の入力欄を空にし、追加に戻す
  mutating func resetTerm() {
    termInput = ""
    editingTermIndex = nil
  }

  /// 辞書語を削除したとき。編集中の行を削除したら入力欄も空にする
  mutating func termRemoved(at index: Int) {
    if editingTermIndex == index {
      resetTerm()
    } else {
      editingTermIndex = Self.index(editingTermIndex, afterRemoving: index)
    }
  }

  /// 置換ルールの編集を始める。入力欄に今の値を入れる
  mutating func editRule(at index: Int, pattern: String, replacement: String, ignoresCase: Bool) {
    editingRuleIndex = index
    patternInput = pattern
    replacementInput = replacement
    ignoresCaseInput = ignoresCase
  }

  /// 置換ルールの入力欄を空にし、追加に戻す
  mutating func resetRule() {
    patternInput = ""
    replacementInput = ""
    ignoresCaseInput = false
    editingRuleIndex = nil
  }

  /// 置換ルールを削除したとき。編集中の行を削除したら入力欄も空にする
  mutating func ruleRemoved(at index: Int) {
    if editingRuleIndex == index {
      resetRule()
    } else {
      editingRuleIndex = Self.index(editingRuleIndex, afterRemoving: index)
    }
  }

  /// 行を削除した後の、編集中の行の位置。編集中の行を削除したら `nil`
  static func index(_ editing: Int?, afterRemoving removed: Int) -> Int? {
    guard let editing, editing != removed else { return nil }
    return editing > removed ? editing - 1 : editing
  }
}
