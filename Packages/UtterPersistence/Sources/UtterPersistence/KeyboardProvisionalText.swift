import Foundation

/// 話しながら入れる録音（iOS-13）で、入力欄に未確定の文字（marked text）として出している、まだ変わりうる部分。
///
/// 差し替える・消す前に、入力欄が出した直後のままかを確かめるために使う。本文はキーボードの中でだけ持ち、保存・記録しない。
public struct KeyboardProvisionalText: Hashable, Sendable {
  /// 未確定の文字を出す前の入力欄とカーソルの前後
  public let base: KeyboardInsertionUndo
  /// 出している未確定の文字
  public let text: String
  /// カーソルより前の文脈に未確定の文字が見えたか。見せないアプリと、送信などで消えた場合を見分けるのに使う
  private var wasVisible = false
  /// 差し替える前に出していた未確定の文字。文脈への反映が遅れるアプリでは、差し替えた直後はまだこちらが見える
  private var previousText: String?

  public init(base: KeyboardInsertionUndo, text: String) {
    self.base = base
    self.text = text
  }

  /// 未確定の文字を差し替えたもの
  public func replacing(with text: String) -> Self {
    var new = Self(base: base, text: text)
    new.wasVisible = wasVisible
    new.previousText = self.text
    return new
  }

  /// 今の入力欄が、未確定の文字を出した直後のままか。
  ///
  /// 未確定の文字を文脈に含めないアプリもあるため、出す前と同じ文脈も認める。ただし一度でも見えた後に消えていれば、
  /// 送信された・消されたとみなして `false` にする（空になった入力欄へ同じ文字を出し直さない）
  public mutating func isUntouched(
    currentDocument: UUID?, contextBeforeInput: String?, contextAfterInput: String?
  ) -> Bool {
    guard let document = base.documentIdentifier, document == currentDocument,
      let baseBefore = base.contextBeforeAfterInsertion,
      (base.contextAfterAfterInsertion ?? "") == (contextAfterInput ?? "")
    else { return false }
    let before = contextBeforeInput ?? ""
    for shown in [text, previousText].compactMap({ $0 }) {
      let whole = baseBefore + shown
      // 文脈は長さの上限で先頭が切れることがある
      if before == whole || (before.hasSuffix(shown) && whole.hasSuffix(before)) {
        wasVisible = true
        return true
      }
    }
    return !wasVisible && before == baseBefore
  }
}

// 本文をログに出さないよう、文字列表現とリフレクションには文字数だけを出す。
extension KeyboardProvisionalText: CustomStringConvertible, CustomReflectable {
  public var description: String { "KeyboardProvisionalText(length: \(text.count))" }

  public var customMirror: Mirror { Mirror(self, children: ["length": text.count]) }
}
