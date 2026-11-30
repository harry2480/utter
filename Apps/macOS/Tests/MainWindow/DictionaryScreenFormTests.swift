import Testing

/// 辞書画面の入力欄と編集中の行（#314）
struct DictionaryScreenFormTests {
  @Test("最初は辞書の一覧で、入力欄は空、追加のとき")
  func defaults() {
    let form = DictionaryScreenForm()
    #expect(form.section == .terms)
    #expect(form.termInput.isEmpty)
    #expect(form.editingTerm == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.replacementInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
    #expect(form.editingRule == nil)
  }

  @Test("切り替えは辞書・置換の順")
  func sections() {
    #expect(DictionaryScreenSection.allCases.map(\.title) == ["辞書", "置換"])
  }

  @Test("説明は、辞書語が整形に渡りクラウドへ送ること、置換が端末の中で行われ送らないことを伝える")
  func summaries() {
    #expect(DictionaryScreenSection.terms.summary.contains("整形に渡り"))
    #expect(DictionaryScreenSection.terms.summary.contains("スタイル区分"))
    #expect(DictionaryScreenSection.terms.summary.contains("Edit Mode"))
    #expect(DictionaryScreenSection.rules.summary.contains("この Mac の中"))
    #expect(DictionaryScreenSection.rules.summary.contains("送りません"))
  }

  @Test("辞書語の編集を始めると、入力欄に今の値が入り、取り消すと空に戻る")
  func editAndResetTerm() {
    var form = DictionaryScreenForm()
    form.editTerm(spelling: "utter")
    #expect(form.editingTerm == "utter")
    #expect(form.termInput == "utter")
    form.resetTerm()
    #expect(form.editingTerm == nil)
    #expect(form.termInput.isEmpty)
  }

  @Test("置換ルールの編集を始めると、入力欄に今の値が入り、取り消すと空に戻る")
  func editAndResetRule() {
    var form = DictionaryScreenForm()
    form.editRule(pattern: "あったー", replacement: "utter", ignoresCase: true)
    #expect(form.editingRule == "あったー")
    #expect(form.patternInput == "あったー")
    #expect(form.replacementInput == "utter")
    #expect(form.ignoresCaseInput)
    form.resetRule()
    #expect(form.editingRule == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.replacementInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
  }

  @Test("編集中の行の位置は、送る時点の辞書で引き直す（もう一方の画面で前の行が消えても、同じ行を指す）")
  func editingIndexFollowsCurrentDictionary() {
    var form = DictionaryScreenForm()
    form.editTerm(spelling: "C")
    #expect(form.editingTermIndex(in: ["A", "B", "C", "D"]) == 2)
    #expect(form.editingTermIndex(in: ["B", "C", "D"]) == 1)

    form.editRule(pattern: "し", replacement: "C", ignoresCase: false)
    #expect(form.editingRuleIndex(in: [rule("あ"), rule("い"), rule("し", "C")]) == 2)
    #expect(form.editingRuleIndex(in: [rule("し", "C")]) == 0)
  }

  @Test("編集中の行がもうなければ、位置はない")
  func editingIndexIsNilWhenRowIsGone() {
    var form = DictionaryScreenForm()
    #expect(form.editingTermIndex(in: ["A"]) == nil)
    form.editTerm(spelling: "C")
    #expect(form.editingTermIndex(in: ["A", "B"]) == nil)
    form.editRule(pattern: "し", replacement: "C", ignoresCase: false)
    #expect(form.editingRuleIndex(in: [rule("あ")]) == nil)
  }

  @Test("もう一方の画面で編集中の置換ルールの中身が変わったら、位置はない（古い入力で上書きしない）")
  func editingRuleIndexIsNilWhenRuleChanged() {
    var form = DictionaryScreenForm()
    form.editRule(pattern: "し", replacement: "A", ignoresCase: false)
    #expect(form.editingRuleIndex(in: [rule("し", "B")]) == nil)
    #expect(form.editingRuleIndex(in: [rule("し", "A", ignoresCase: true)]) == nil)
  }

  @Test("もう一方の画面で編集中の置換ルールが更新されたら、入力欄を空にして追加に戻る")
  func reconcileResetsWhenEditingRuleChanged() {
    var form = DictionaryScreenForm()
    form.editRule(pattern: "し", replacement: "A", ignoresCase: false)
    form.replacementInput = "A2"
    form.reconcile(terms: [], rules: [rule("し", "B")])
    #expect(form.editingRule == nil)
    #expect(form.replacementInput.isEmpty)
  }

  @Test("ほかの画面で編集中の行が消されたら、入力欄を空にして追加に戻る")
  func reconcileResetsWhenEditingRowIsRemoved() {
    var form = DictionaryScreenForm()
    form.editTerm(spelling: "C")
    form.editRule(pattern: "し", replacement: "C", ignoresCase: true)
    form.reconcile(terms: ["A", "B"], rules: [rule("し", "C", ignoresCase: true)])
    #expect(form.editingTerm == nil)
    #expect(form.termInput.isEmpty)
    #expect(form.editingRule == "し")
    #expect(form.patternInput == "し")

    form.reconcile(terms: ["A"], rules: [rule("あ")])
    #expect(form.editingRule == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
  }

  @Test("ほかの行が足されたり消されたりしても、編集中の行が残っていれば編集を続ける")
  func reconcileKeepsEditingRow() {
    var form = DictionaryScreenForm()
    form.editTerm(spelling: "C")
    form.termInput = "C2"
    form.reconcile(terms: ["C", "D", "E"], rules: [])
    #expect(form.editingTerm == "C")
    #expect(form.termInput == "C2")
  }

  @Test("追加の入力中は、辞書が変わっても入力欄はそのまま")
  func reconcileKeepsAddingInput() {
    var form = DictionaryScreenForm()
    form.termInput = "入力中"
    form.patternInput = "読み"
    form.reconcile(terms: [], rules: [])
    #expect(form.termInput == "入力中")
    #expect(form.patternInput == "読み")
  }

  private func rule(_ pattern: String, _ replacement: String = "x", ignoresCase: Bool = false)
    -> DictionaryRuleSnapshot
  {
    DictionaryRuleSnapshot(pattern: pattern, replacement: replacement, ignoresCase: ignoresCase)
  }
}
