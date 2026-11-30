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
      "固有名詞や専門用語など、表記を保ちたい語を登録します。辞書語は整形に渡り、クラウド整形（Claude / ChatGPT）や Edit Mode を使うときは、スタイル区分と一緒にクラウドへ送ります。パスワードなどの秘密情報は登録しないでください"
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
/// 編集中の行は位置ではなく中身（辞書語の表記・置換ルールの読み。どちらも辞書の中で重ならない）で持ち、送るときに位置を引き直す。
/// 旧辞書ウィンドウと `DictionaryEditorModel` を共有するため、もう一方の画面で行を足したり消したりしても、別の行を書き換えない。
/// もう一方の画面で編集中の行を消したり、編集中の置換ルールの中身を変えたりしたら、編集をやめる（古い入力で上書きしない）
struct DictionaryScreenForm: Equatable, Sendable {
  var section: DictionaryScreenSection = .terms

  var termInput = ""
  /// 編集中の辞書語の表記。追加のときは `nil`
  private(set) var editingTerm: String?

  var patternInput = ""
  var replacementInput = ""
  var ignoresCaseInput = false
  /// 編集を始めたときの置換ルール。追加のときは `nil`
  private(set) var editingRuleOriginal: DictionaryRuleSnapshot?

  /// 編集中の置換ルールの読み。追加のときは `nil`
  var editingRule: String? { editingRuleOriginal?.pattern }

  /// 辞書語の編集を始める。入力欄に今の値を入れる
  mutating func editTerm(spelling: String) {
    editingTerm = spelling
    termInput = spelling
  }

  /// 辞書語の入力欄を空にし、追加に戻す
  mutating func resetTerm() {
    termInput = ""
    editingTerm = nil
  }

  /// 置換ルールの編集を始める。入力欄に今の値を入れる
  mutating func editRule(pattern: String, replacement: String, ignoresCase: Bool) {
    editingRuleOriginal = DictionaryRuleSnapshot(
      pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
    patternInput = pattern
    replacementInput = replacement
    ignoresCaseInput = ignoresCase
  }

  /// 置換ルールの入力欄を空にし、追加に戻す
  mutating func resetRule() {
    patternInput = ""
    replacementInput = ""
    ignoresCaseInput = false
    editingRuleOriginal = nil
  }

  /// 辞書の今の中身に合わせる。編集中の行がなくなっていたら（この画面かもう一方の画面で消したら）、
  /// または編集中の置換ルールの中身が編集を始めたときと変わっていたら（もう一方の画面で更新したら）、入力欄を空にして追加に戻す
  mutating func reconcile(terms: [String], rules: [DictionaryRuleSnapshot]) {
    if let editingTerm, !terms.contains(editingTerm) {
      resetTerm()
    }
    if let editingRuleOriginal, !rules.contains(editingRuleOriginal) {
      resetRule()
    }
  }

  /// 編集中の辞書語の、今の辞書での位置。編集中でないか、もうなければ `nil`
  func editingTermIndex(in terms: [String]) -> Int? {
    editingTerm.flatMap { terms.firstIndex(of: $0) }
  }

  /// 編集中の置換ルールの、今の辞書での位置。編集中でないか、もうないか、中身が変わっていれば `nil`
  func editingRuleIndex(in rules: [DictionaryRuleSnapshot]) -> Int? {
    editingRuleOriginal.flatMap { rules.firstIndex(of: $0) }
  }
}

/// 置換ルールの中身（読み・表記・大文字小文字を区別しないか）。編集中のルールが変わったかを見る
struct DictionaryRuleSnapshot: Equatable, Sendable {
  let pattern: String
  let replacement: String
  let ignoresCase: Bool
}
