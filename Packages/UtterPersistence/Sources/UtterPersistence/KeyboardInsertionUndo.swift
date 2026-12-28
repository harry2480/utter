import Foundation

/// キーボードが最後に入れた本文と入れた入力欄。「取り消す」で消してよいかの判定に使う（入れてから直す, iOS-05）。
///
/// 判定は安全側に倒す。迷うとき（別の入力欄・入力欄を区別できない・カーソルの前が本文と一致すると言い切れない）は消さない。
/// 本文はキーボードの中でだけ持ち、保存・記録しない。
public struct KeyboardInsertionUndo: Hashable, Sendable {
  /// 入れた本文
  public let text: String
  /// 入れた入力欄（`UITextDocumentProxy.documentIdentifier`）
  public let documentIdentifier: UUID?
  /// 入れた直後のカーソルより前の文脈と後の文脈（`documentContextBeforeInput` / `documentContextAfterInput`）。
  /// 取り消すときに今の文脈と比べ、入れた後に文字を打った・消した・カーソルを動かした（同じ本文が別の位置にあるときを含む）
  /// ことを見分ける。わからなければ `nil`
  public let contextBeforeAfterInsertion: String?
  public let contextAfterAfterInsertion: String?

  public init(
    text: String, documentIdentifier: UUID?, contextBeforeAfterInsertion: String?,
    contextAfterAfterInsertion: String?
  ) {
    self.text = text
    self.documentIdentifier = documentIdentifier
    self.contextBeforeAfterInsertion = contextBeforeAfterInsertion
    self.contextAfterAfterInsertion = contextAfterAfterInsertion
  }

  /// 入れた直後のままか。同じ入力欄で、カーソルの前後の文脈が変わっていない。
  /// 話しながら入れる（iOS-13）ときに、続けて入れてよいかの判定にも使う。入力欄・入れた直後の文脈がわからなければ `false`
  public func isUntouched(
    currentDocument: UUID?, contextBeforeInput: String?, contextAfterInput: String?
  ) -> Bool {
    guard let documentIdentifier, documentIdentifier == currentDocument,
      let contextBeforeAfterInsertion
    else { return false }
    return contextBeforeAfterInsertion == (contextBeforeInput ?? "")
      && (contextAfterAfterInsertion ?? "") == (contextAfterInput ?? "")
  }

  /// 話しながら続けて入れた分（`earlier` の後に `text`）をまとめて取り消すときに消す文字数（iOS-13）。消さないなら `nil`。
  ///
  /// 途中でカーソルや文字が変わったこと（`wasDisturbed`）があれば、`earlier` が直されているかもしれない。
  /// 全体が見えて確かめられるときだけ消す（直した後に末尾へ戻ると、見える範囲だけでは区別できないため）
  public func deletionCount(
    after earlier: String, wasDisturbed: Bool,
    currentDocument: UUID?, contextBeforeInput: String?, contextAfterInput: String?
  ) -> Int? {
    guard
      let count = deletionCount(
        currentDocument: currentDocument, contextBeforeInput: contextBeforeInput,
        contextAfterInput: contextAfterInput)
    else { return nil }
    guard !earlier.isEmpty else { return count }
    let whole = earlier + text
    guard !wasDisturbed || (contextBeforeInput ?? "").hasSuffix(whole) else { return nil }
    return whole.count
  }

  /// 取り消すときに消す文字数（`deleteBackward()` の回数）。消さないなら `nil`。
  ///
  /// 次のすべてを満たすときだけ消す。
  /// - 入れたときと今の入力欄がどちらもわかり、同じである（同じアプリの別の入力欄では消さない）
  /// - カーソルより前と後の文脈が、入れた直後と同じである。入れた後に文字を打った・消した・カーソルを動かしたら消さない
  ///   （同じ本文が別の位置にあり、その直後へカーソルを動かした場合に、その本文を消さないため）。
  ///   入れた直後の文脈がわからなければ消さない
  /// - カーソルより前の文脈が本文で終わる。文脈が本文より短い場合（改行を含む本文で、iOS が改行の後からしか
  ///   文脈を返さないとき）は、文脈が空でなく本文の末尾と一致し、文脈の切れ目が本文の改行の位置にあるときに限る
  ///   （文脈の直前が本文の改行か、文脈が改行から始まる）。長さの上限で切れたなど、改行で説明できなければ消さない
  /// - Parameters:
  ///   - currentDocument: 今の入力欄の `documentIdentifier`
  ///   - contextBeforeInput: 今のカーソルより前の文脈（`documentContextBeforeInput`）
  ///   - contextAfterInput: 今のカーソルより後の文脈（`documentContextAfterInput`）
  public func deletionCount(
    currentDocument: UUID?, contextBeforeInput: String?, contextAfterInput: String?
  ) -> Int? {
    guard !text.isEmpty,
      isUntouched(
        currentDocument: currentDocument, contextBeforeInput: contextBeforeInput,
        contextAfterInput: contextAfterInput)
    else {
      return nil
    }
    let context = contextBeforeInput ?? ""
    if context.count >= text.count {
      return context.hasSuffix(text) ? text.count : nil
    }
    // 文脈が本文より短い。改行で切れたと説明できるときだけ、文脈は本文の続きとみなす
    guard !context.isEmpty, text.hasSuffix(context) else { return nil }
    let head = text.dropLast(context.count)
    let cutAtNewline = head.last?.isNewline == true || context.first?.isNewline == true
    return cutAtNewline ? text.count : nil
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには文字数だけを出す。
extension KeyboardInsertionUndo: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "KeyboardInsertionUndo(length: \(text.count))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["length": text.count])
  }
}
