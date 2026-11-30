import Testing

/// 辞書画面の入力欄と編集中の行（#314）
struct DictionaryScreenFormTests {
  @Test("最初は辞書の一覧で、入力欄は空、追加のとき")
  func defaults() {
    let form = DictionaryScreenForm()
    #expect(form.section == .terms)
    #expect(form.termInput.isEmpty)
    #expect(form.editingTermIndex == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.replacementInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
    #expect(form.editingRuleIndex == nil)
  }

  @Test("切り替えは辞書・置換の順")
  func sections() {
    #expect(DictionaryScreenSection.allCases.map(\.title) == ["辞書", "置換"])
  }

  @Test("説明は、辞書語が整形に渡りクラウドへ送ること、置換が端末の中で行われ送らないことを伝える")
  func summaries() {
    #expect(DictionaryScreenSection.terms.summary.contains("整形に渡り"))
    #expect(DictionaryScreenSection.terms.summary.contains("スタイル区分"))
    #expect(DictionaryScreenSection.rules.summary.contains("この Mac の中"))
    #expect(DictionaryScreenSection.rules.summary.contains("送りません"))
  }

  @Test("辞書語の編集を始めると、入力欄に今の値が入り、取り消すと空に戻る")
  func editAndResetTerm() {
    var form = DictionaryScreenForm()
    form.editTerm(at: 2, spelling: "utter")
    #expect(form.editingTermIndex == 2)
    #expect(form.termInput == "utter")
    form.resetTerm()
    #expect(form.editingTermIndex == nil)
    #expect(form.termInput.isEmpty)
  }

  @Test("置換ルールの編集を始めると、入力欄に今の値が入り、取り消すと空に戻る")
  func editAndResetRule() {
    var form = DictionaryScreenForm()
    form.editRule(at: 1, pattern: "あったー", replacement: "utter", ignoresCase: true)
    #expect(form.editingRuleIndex == 1)
    #expect(form.patternInput == "あったー")
    #expect(form.replacementInput == "utter")
    #expect(form.ignoresCaseInput)
    form.resetRule()
    #expect(form.editingRuleIndex == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.replacementInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
  }

  @Test("編集中の行より前を削除すると、編集中の位置が1つ前にずれる")
  func removingEarlierRowShiftsEditingIndex() {
    var form = DictionaryScreenForm()
    form.editTerm(at: 3, spelling: "語")
    form.termRemoved(at: 1)
    #expect(form.editingTermIndex == 2)
    #expect(form.termInput == "語")

    form.editRule(at: 3, pattern: "読み", replacement: "表記", ignoresCase: false)
    form.ruleRemoved(at: 0)
    #expect(form.editingRuleIndex == 2)
    #expect(form.patternInput == "読み")
  }

  @Test("編集中の行より後を削除しても、編集中の位置は変わらない")
  func removingLaterRowKeepsEditingIndex() {
    var form = DictionaryScreenForm()
    form.editTerm(at: 1, spelling: "語")
    form.termRemoved(at: 4)
    #expect(form.editingTermIndex == 1)

    form.editRule(at: 1, pattern: "読み", replacement: "表記", ignoresCase: false)
    form.ruleRemoved(at: 4)
    #expect(form.editingRuleIndex == 1)
  }

  @Test("編集中の行を削除すると、入力欄も空にして追加に戻る")
  func removingEditingRowResetsInput() {
    var form = DictionaryScreenForm()
    form.editTerm(at: 1, spelling: "語")
    form.termRemoved(at: 1)
    #expect(form.editingTermIndex == nil)
    #expect(form.termInput.isEmpty)

    form.editRule(at: 0, pattern: "読み", replacement: "表記", ignoresCase: true)
    form.ruleRemoved(at: 0)
    #expect(form.editingRuleIndex == nil)
    #expect(form.patternInput.isEmpty)
    #expect(form.ignoresCaseInput == false)
  }

  @Test("追加の入力中に行を削除しても、入力欄はそのまま")
  func removingWhileAddingKeepsInput() {
    var form = DictionaryScreenForm()
    form.termInput = "入力中"
    form.termRemoved(at: 0)
    #expect(form.editingTermIndex == nil)
    #expect(form.termInput == "入力中")
  }
}
