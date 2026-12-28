import Foundation
import Testing
import UtterPersistence

/// キーボードの「取り消す」で、入れた本文を消してよいか（iOS-05）。迷えば消さない。
struct KeyboardInsertionUndoTests {
  private let document = UUID()

  /// 入れた直後の文脈が `before` / `after` だったときの取り消しの情報
  private func undo(
    _ text: String, document: UUID?, before: String?, after: String? = ""
  ) -> KeyboardInsertionUndo {
    KeyboardInsertionUndo(
      text: text, documentIdentifier: document, contextBeforeAfterInsertion: before,
      contextAfterAfterInsertion: after)
  }

  /// 入れた直後から文脈が変わっていない（`before` / `after` のまま）ときに消す文字数
  private func unchangedCount(
    _ text: String, before: String?, after: String? = ""
  ) -> Int? {
    undo(text, document: document, before: before, after: after)
      .deletionCount(
        currentDocument: document, contextBeforeInput: before, contextAfterInput: after)
  }

  @Test("iOS-05: 同じ入力欄で入れた直後のまま、カーソルの直前が入れた本文なら、本文の文字数だけ消す")
  func deletesInSameDocument() {
    #expect(unchangedCount("明日の会議。", before: "前の文。明日の会議。") == 6)
    #expect(unchangedCount("明日の会議。", before: "明日の会議。") == 6)
    #expect(unchangedCount("明日の会議。", before: "明日の会議。", after: "後の文。") == 6)
  }

  @Test("iOS-13: 文脈が短く切れていても、同じ入力欄で前後の文脈が変わっていなければ続けて入れる。変わればやめる")
  func untouchedAllowsContinuing() {
    let undo = undo("今日は晴れ。明日は", document: document, before: "明日は")
    let untouched = { (id: UUID?, before: String?, after: String?) in
      undo.isUntouched(currentDocument: id, contextBeforeInput: before, contextAfterInput: after)
    }
    #expect(untouched(document, "明日は", nil))
    #expect(!untouched(document, "今日は晴れ。", "明日は"))
    #expect(!untouched(document, "明日は雨", ""))
    #expect(!untouched(UUID(), "明日は", ""))
    #expect(!untouched(nil, "明日は", ""))
  }

  @Test("iOS-13: 話しながら入れた分はまとめて消す。途中で変わったことがあれば、全体が見えるときだけ消す")
  func deletesStreamedTextTogether() {
    let undo = undo("明日は。", document: document, before: "晴れ。明日は。")
    let count = { (earlier: String, wasDisturbed: Bool) in
      undo.deletionCount(
        after: earlier, wasDisturbed: wasDisturbed, currentDocument: document,
        contextBeforeInput: "晴れ。明日は。", contextAfterInput: "")
    }
    #expect(count("今日は晴れ。", false) == 10)
    #expect(count("今日は晴れ。", true) == nil)
    #expect(count("晴れ。", true) == 7)
    #expect(count("", true) == 4)
  }

  @Test("iOS-05: 同じアプリの別の入力欄に移ったら、直前の文字が同じでも消さない")
  func doesNotDeleteInAnotherDocument() {
    let undo = undo("明日の会議。", document: document, before: "明日の会議。")

    #expect(
      undo.deletionCount(
        currentDocument: UUID(), contextBeforeInput: "明日の会議。", contextAfterInput: "") == nil)
  }

  @Test("iOS-05: 入れたとき・今の入力欄のどちらかを区別できなければ消さない")
  func doesNotDeleteWithoutDocumentIdentifier() {
    let unknownAtInsert = undo("明日の会議。", document: nil, before: "明日の会議。")
    #expect(
      unknownAtInsert.deletionCount(
        currentDocument: document, contextBeforeInput: "明日の会議。", contextAfterInput: "") == nil)
    #expect(
      unknownAtInsert.deletionCount(
        currentDocument: nil, contextBeforeInput: "明日の会議。", contextAfterInput: "") == nil)

    let known = undo("明日の会議。", document: document, before: "明日の会議。")
    #expect(
      known.deletionCount(currentDocument: nil, contextBeforeInput: "明日の会議。", contextAfterInput: "")
        == nil)
  }

  @Test("iOS-05: 入れた後に文字を打った・消した・カーソルを動かしたら消さない")
  func doesNotDeleteAfterEditing() {
    let undo = undo("明日の会議。", document: document, before: "前の文。明日の会議。", after: "後の文。")

    func count(_ before: String?, _ after: String?) -> Int? {
      undo.deletionCount(
        currentDocument: document, contextBeforeInput: before, contextAfterInput: after)
    }
    #expect(count("前の文。明日の会議。あ", "後の文。") == nil)
    #expect(count("前の文。明日の", "会議。後の文。") == nil)
    #expect(count("前の文。明日の会議。", "") == nil)
    #expect(count(nil, "後の文。") == nil)
    #expect(count("", "後の文。") == nil)
  }

  @Test("iOS-05: 同じ本文が別の位置にあり、その直後へカーソルを動かしたら、その本文を消さない")
  func doesNotDeleteSameTextElsewhere() {
    // 「明日の会議。」を文の末尾に入れた後、先頭にあった同じ「明日の会議。」の直後へカーソルを動かした
    let undo = undo("明日の会議。", document: document, before: "明日の会議。と、明日の会議。", after: "")

    #expect(
      undo.deletionCount(
        currentDocument: document, contextBeforeInput: "明日の会議。", contextAfterInput: "と、明日の会議。")
        == nil)
  }

  @Test("iOS-05: 入れた直後の文脈がわからなければ消さない")
  func doesNotDeleteWithoutContextAtInsertion() {
    let undo = undo("明日の会議。", document: document, before: nil)

    #expect(
      undo.deletionCount(
        currentDocument: document, contextBeforeInput: "明日の会議。", contextAfterInput: "")
        == nil)
  }

  @Test("iOS-05: 改行を含む本文で文脈が改行の後から返るときは、本文の全体を消す")
  func deletesWhenContextIsCutAtNewline() {
    #expect(unchangedCount("一行目。\n二行目。", before: "二行目。") == 9)
    #expect(unchangedCount("一行目。\n二行目。", before: "\n二行目。") == 9)
  }

  @Test("iOS-05: 文脈が本文より短くても、改行の位置で切れたと言えなければ消さない")
  func doesNotDeleteWhenContextIsCutElsewhere() {
    // 長さの上限で切れた・本文の途中から一致するだけでは、カーソルの前が本文とは言い切れない
    #expect(unchangedCount("一行目。\n二行目。", before: "行目。") == nil)
    #expect(unchangedCount("明日の会議。", before: "会議。") == nil)
    #expect(unchangedCount("明日の会議。", before: "") == nil)
  }

  @Test("iOS-05: 空の本文は消さない")
  func doesNotDeleteEmptyText() {
    #expect(unchangedCount("", before: "前の文。") == nil)
  }

  @Test("プライバシー: 取り消しの情報の文字列表現とリフレクションに本文を出さない")
  func doesNotExposeText() {
    let value = undo("秘密の本文", document: document, before: "前の文。秘密の本文")
    #expect(!String(describing: value).contains("秘密"))
    #expect(!String(reflecting: value).contains("秘密"))
    #expect(String(describing: value).contains("5"))
    #expect(Mirror(reflecting: value).children.map(\.label) == ["length"])
  }
}
