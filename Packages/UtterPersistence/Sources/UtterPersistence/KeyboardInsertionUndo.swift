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

  public init(text: String, documentIdentifier: UUID?) {
    self.text = text
    self.documentIdentifier = documentIdentifier
  }

  /// 取り消すときに消す文字数（`deleteBackward()` の回数）。消さないなら `nil`。
  ///
  /// 次のすべてを満たすときだけ消す。
  /// - 入れたときと今の入力欄がどちらもわかり、同じである（同じアプリの別の入力欄では消さない）
  /// - カーソルより前の文脈が本文で終わる。文脈が本文より短い場合（改行を含む本文で、iOS が改行の後からしか
  ///   文脈を返さないとき）は、文脈が空でなく本文の末尾と一致し、文脈の切れ目が本文の改行の位置にあるときに限る
  ///   （文脈の直前が本文の改行か、文脈が改行から始まる）。長さの上限で切れたなど、改行で説明できなければ消さない
  /// - Parameters:
  ///   - currentDocument: 今の入力欄の `documentIdentifier`
  ///   - contextBeforeInput: 今のカーソルより前の文脈（`documentContextBeforeInput`）
  public func deletionCount(currentDocument: UUID?, contextBeforeInput: String?) -> Int? {
    guard !text.isEmpty, let documentIdentifier, let currentDocument,
      documentIdentifier == currentDocument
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
