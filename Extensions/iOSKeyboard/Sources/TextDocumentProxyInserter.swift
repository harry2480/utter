import UIKit
import UtterCore
import UtterPersistence

extension KeyboardInputField {
  /// 入力欄の属性を OS 非依存の値にする。取れない属性は `unknown`（安全側, iOS-09）
  @MainActor
  init(_ proxy: any UITextDocumentProxy) {
    let secure: SensitiveSignal = proxy.isSecureTextEntry.map { $0 ? .on : .off } ?? .unknown
    let phone: SensitiveSignal =
      proxy.keyboardType.map { $0 == .phonePad || $0 == .namePhonePad ? .on : .off } ?? .unknown
    self.init(secureTextEntry: secure, phoneNumber: phone)
  }
}

extension UITextDocumentProxy {
  /// 今の入力欄の ID。入力欄とまだつながっていない（キーボードを作った直後など）ときは `nil`。
  ///
  /// SDK では `documentIdentifier` を `nil` にならない `UUID` として宣言しているが、実際には `nil` が返ることがあり、
  /// そのまま読むと `UUID` への変換で落ちる。Objective-C のまま受け取り、`nil` は `nil` として扱う
  var currentDocumentIdentifier: UUID? {
    let selector = NSSelectorFromString("documentIdentifier")
    guard let object = self as? NSObject, object.responds(to: selector) else { return nil }
    return object.perform(selector)?.takeUnretainedValue() as? UUID
  }
}

/// `UITextDocumentProxy` で入力欄へ本文を挿入する（iOS-05）。挿入はこの経路だけを使う。
///
/// 挿入の直前（確保の読み書きを待った後）に、挿入を始めたときの表示が続いているか（閉じて表示し直していないか,
/// #271）と、その時点の入力欄の制限をもう一度確かめ、どちらかに通らなければ挿入しない。
/// 挿入できたかは、挿入の前後のカーソルより前の文脈を UtterPersistence の判定に渡して決める。
/// 文脈は判定にだけ使い、保存・記録しない。
///
/// 最後に入れた本文と入れた入力欄はキーボードの中でだけ覚え、「取り消す」に使う（保存・記録しない）。
@MainActor
final class TextDocumentProxyInserter: SharedResultTextInserter, KeyboardStreamingField {
  private weak var controller: UIInputViewController?
  /// 最後に入れた本文と入れた入力欄。取り消した・忘れたら `nil`
  private var lastInsertion: KeyboardInsertionUndo?
  /// 話しながら入れた文のうち、`lastInsertion` より前に続けて入れた分（iOS-13）。取り消すときにまとめて消す
  private var earlierStreamedText = ""
  /// 話しながら入れている録音の途中か。途中なら、次に入れる文を前に入れた分の続きとして扱う
  private var isStreaming = false

  /// 最後に入れた本文。取り消した・忘れたら `nil`
  var lastInsertedText: String? { lastInsertion?.text }

  init(controller: UIInputViewController) {
    self.controller = controller
  }

  func insert(
    _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> SharedResultInsertionConfirmation {
    // 話しながら入れた分の直後かも確かめるため、前の挿入を忘れる前に判定する（この後、入れるまで待ちはない）
    let isTarget = isStillTarget()
    // 話しながら入れた分の残りなら、取り消しは前に入れた分とまとめる（iOS-13）
    let earlier = isStreaming && canContinueStreaming() ? streamedText : ""
    // 新しい挿入を試す前に、前の挿入は取り消せなくする（挿入しなかった・確認できなかったときに前の取り消しを残さない）
    forgetLastInsertion()
    // 画面から外れたキーボードには挿入しない（待機セッションの停止後に閉じられた場合, iOS-06）
    guard controller?.viewIfLoaded?.window != nil, let proxy = controller?.textDocumentProxy else {
      // キーボードが閉じられた。挿入していないが、確認できないものとして扱う（自動では再挿入しない）
      return .unknown
    }
    // 確保を待つ間に閉じられ、別の入力欄で表示し直された。挿入せず、確認できないものとして扱う（iOS-06, #271）
    guard isTarget else { return .unknown }
    guard KeyboardInputField(proxy).restrictions.isEmpty else {
      // 挿入していないが、確保した結果は挿入結果不明にして自動では再挿入しない（安全側）
      return .unknown
    }
    return insert(text, into: proxy, after: earlier)
  }

  /// 入れて、入ったと確かめられたら取り消せるように覚える。`earlier` は、すぐ前に続けて入れた分
  private func insert(
    _ text: String, into proxy: any UITextDocumentProxy, after earlier: String
  ) -> SharedResultInsertionConfirmation {
    let before = proxy.documentContextBeforeInput
    let document = proxy.currentDocumentIdentifier
    proxy.insertText(text)
    let after = proxy.documentContextBeforeInput
    let confirmation = SharedResultInsertionConfirmation(
      insertedText: text, contextBefore: before, contextAfter: after)
    // 入ったと確認できたときだけ取り消せるようにする。入力欄が変更を拒んだ（文脈が変わらない）ときに
    // 取り消すと、もとからあった同じ文字を消してしまうため
    if confirmation == .confirmed {
      lastInsertion = KeyboardInsertionUndo(
        text: text, documentIdentifier: document, contextBeforeAfterInsertion: after ?? "",
        contextAfterAfterInsertion: proxy.documentContextAfterInput)
      earlierStreamedText = earlier
    }
    return confirmation
  }

  // MARK: 話しながら入れる（iOS-13）

  private var streamedText: String { earlierStreamedText + (lastInsertion?.text ?? "") }

  func insertStreamed(_ text: String, isFirst: Bool) -> Bool {
    guard controller?.viewIfLoaded?.window != nil, let proxy = controller?.textDocumentProxy,
      KeyboardInputField(proxy).restrictions.isEmpty, isFirst || canContinueStreaming()
    else { return false }
    let earlier = isFirst ? "" : streamedText
    let previous = lastInsertion
    let previousEarlier = earlierStreamedText
    guard insert(text, into: proxy, after: earlier) == .confirmed else {
      // 入ったと確かめられない。前に入れた分の取り消しは、入力欄が変わっていなければ使える
      lastInsertion = isFirst ? nil : previous
      earlierStreamedText = isFirst ? "" : previousEarlier
      return false
    }
    isStreaming = true
    return true
  }

  func canContinueStreaming() -> Bool {
    guard let lastInsertion, controller?.viewIfLoaded?.window != nil,
      let proxy = controller?.textDocumentProxy, KeyboardInputField(proxy).restrictions.isEmpty
    else { return false }
    return lastInsertion.isUntouched(
      currentDocument: proxy.currentDocumentIdentifier,
      contextBeforeInput: proxy.documentContextBeforeInput,
      contextAfterInput: proxy.documentContextAfterInput)
  }

  /// 録音が終わった。次に入れる文を続きとして扱わない（入れた分の取り消しは残す）
  func endStreaming() {
    isStreaming = false
  }

  /// 最後に入れた本文を入力欄から消す（入れてから直す）。
  ///
  /// 入れた入力欄と同じ欄で、カーソルの前後の文脈が入れた直後のままで、カーソルの直前がまだその本文のときだけ消す
  /// （判定は `KeyboardInsertionUndo`）。
  /// 入れた後に文字を打った・カーソルを動かした・別の入力欄に移った・制限のある入力欄では消さない。迷えば消さない。
  /// - Returns: 消したら `true`。消さなかったら `false`（どちらでも、覚えていた本文は忘れる）
  func undoLastInsertion() -> Bool {
    guard let insertion = lastInsertion, let proxy = controller?.textDocumentProxy else {
      return false
    }
    let earlier = earlierStreamedText
    forgetLastInsertion()
    guard KeyboardInputField(proxy).restrictions.isEmpty else { return false }
    // 話しながら入れた分は、続けて入れたことを1回ずつ確かめてあるため、最後の分が残っていればまとめて消す
    guard
      insertion.deletionCount(
        currentDocument: proxy.currentDocumentIdentifier,
        contextBeforeInput: proxy.documentContextBeforeInput,
        contextAfterInput: proxy.documentContextAfterInput) != nil
    else {
      return false
    }
    for _ in 0..<(earlier + insertion.text).count {
      proxy.deleteBackward()
    }
    return true
  }

  /// 最後に入れた本文を忘れる（キーボードを閉じた・次の録音を始めたとき）
  func forgetLastInsertion() {
    lastInsertion = nil
    earlierStreamedText = ""
    isStreaming = false
  }
}
