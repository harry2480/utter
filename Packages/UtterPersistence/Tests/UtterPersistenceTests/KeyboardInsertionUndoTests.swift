import Foundation
import Testing
import UtterPersistence

/// キーボードの「取り消す」で、入れた本文を消してよいか（iOS-05）。迷えば消さない。
struct KeyboardInsertionUndoTests {
  private let document = UUID()

  @Test("iOS-05: 同じ入力欄でカーソルの直前が入れた本文なら、本文の文字数だけ消す")
  func deletesInSameDocument() {
    let undo = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)

    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "前の文。明日の会議。") == 6)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "明日の会議。") == 6)
  }

  @Test("iOS-05: 同じアプリの別の入力欄に移ったら、直前の文字が同じでも消さない")
  func doesNotDeleteInAnotherDocument() {
    let undo = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)

    #expect(undo.deletionCount(currentDocument: UUID(), contextBeforeInput: "明日の会議。") == nil)
  }

  @Test("iOS-05: 入れたとき・今の入力欄のどちらかを区別できなければ消さない")
  func doesNotDeleteWithoutDocumentIdentifier() {
    let unknownAtInsert = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: nil)
    #expect(
      unknownAtInsert.deletionCount(currentDocument: document, contextBeforeInput: "明日の会議。") == nil)
    #expect(
      unknownAtInsert.deletionCount(currentDocument: nil, contextBeforeInput: "明日の会議。") == nil)

    let known = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)
    #expect(known.deletionCount(currentDocument: nil, contextBeforeInput: "明日の会議。") == nil)
  }

  @Test("iOS-05: 入れた後に文字を打った・カーソルを動かしたら消さない")
  func doesNotDeleteAfterEditing() {
    let undo = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)

    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "明日の会議。あ") == nil)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "明日の") == nil)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: nil) == nil)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "") == nil)
  }

  @Test("iOS-05: 改行を含む本文で文脈が改行の後から返るときは、本文の全体を消す")
  func deletesWhenContextIsCutAtNewline() {
    let undo = KeyboardInsertionUndo(text: "一行目。\n二行目。", documentIdentifier: document)

    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "二行目。") == 9)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "\n二行目。") == 9)
  }

  @Test("iOS-05: 文脈が本文より短くても、改行の位置で切れたと言えなければ消さない")
  func doesNotDeleteWhenContextIsCutElsewhere() {
    // 長さの上限で切れた・本文の途中から一致するだけでは、カーソルの前が本文とは言い切れない
    let undo = KeyboardInsertionUndo(text: "一行目。\n二行目。", documentIdentifier: document)
    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "行目。") == nil)

    let noNewline = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)
    #expect(noNewline.deletionCount(currentDocument: document, contextBeforeInput: "会議。") == nil)
  }

  @Test("iOS-05: 空の本文は消さない")
  func doesNotDeleteEmptyText() {
    let undo = KeyboardInsertionUndo(text: "", documentIdentifier: document)

    #expect(undo.deletionCount(currentDocument: document, contextBeforeInput: "前の文。") == nil)
  }

  @Test("iOS-05: 文字列表現に本文を出さない")
  func descriptionHidesText() {
    let undo = KeyboardInsertionUndo(text: "明日の会議。", documentIdentifier: document)

    #expect(!String(describing: undo).contains("会議"))
    #expect(!String(reflecting: undo).contains("会議"))
  }
}
