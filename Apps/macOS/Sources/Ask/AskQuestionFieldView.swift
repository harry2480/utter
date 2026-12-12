import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 聞くパネルの質問の入力欄（ASK-01）。
///
/// Enter で送り、⌘Enter で改行する。⌘↑ で履歴を開く。日本語入力の変換中（未確定の文字がある間）の Enter は入力メソッドの確定に使い、送らない。
/// SwiftUI の `TextField` では変換の確定の Enter と送る Enter を区別できないため、`NSTextView` で受ける。
/// 翻訳パネルの「@」の状況の入力（#442）にも使う（改行は入れず、履歴も開かない）
struct AskQuestionFieldView: NSViewRepresentable {
  @Binding var text: String
  var placeholder: String
  var isEnabled: Bool
  /// 読み上げで伝える入力欄の名前
  var accessibilityLabel = "質問"
  /// ⌘Enter で改行を入れるか
  var allowsNewline = true
  var onSubmit: () -> Void
  var onHistory: () -> Void = {}

  func makeNSView(context: Context) -> NSScrollView {
    let textView = AskQuestionTextView()
    textView.delegate = context.coordinator
    textView.isRichText = false
    textView.allowsUndo = true
    textView.font = .preferredFont(forTextStyle: .body)
    textView.drawsBackground = false
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.textContainerInset = NSSize(width: 4, height: 6)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.setAccessibilityLabel(accessibilityLabel)
    let scrollView = NSScrollView()
    scrollView.documentView = textView
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    // 開いたらすぐ打てるよう、表示されたらフォーカスを移す
    DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = scrollView.documentView as? AskQuestionTextView else { return }
    if textView.string != text, !textView.hasMarkedText() {
      textView.string = text
      textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
    }
    textView.isEditable = isEnabled
    textView.placeholder = placeholder
    textView.allowsNewline = allowsNewline
    textView.onSubmit = { context.coordinator.parent.onSubmit() }
    textView.onHistory = { context.coordinator.parent.onHistory() }
    textView.needsDisplay = true
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: AskQuestionFieldView

    init(parent: AskQuestionFieldView) {
      self.parent = parent
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      parent.text = textView.string
    }
  }
}

/// Enter・⌘Enter・⌘↑ を受ける入力欄
final class AskQuestionTextView: NSTextView {
  var onSubmit: (() -> Void)?
  var onHistory: (() -> Void)?
  var placeholder = ""
  var allowsNewline = true

  override func keyDown(with event: NSEvent) {
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let keyCode = Int(event.keyCode)
    // 変換中のキーは入力メソッドへ渡す（Enter は確定、↑ は候補の選択に使う）
    if hasMarkedText() {
      super.keyDown(with: event)
    } else if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
      if modifiers == .command {
        if allowsNewline { insertNewlineIgnoringFieldEditor(nil) }
      } else if modifiers.isEmpty {
        onSubmit?()
      } else {
        super.keyDown(with: event)
      }
    } else if keyCode == kVK_UpArrow, modifiers == .command {
      onHistory?()
    } else {
      super.keyDown(with: event)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard string.isEmpty, !hasMarkedText(), !placeholder.isEmpty else { return }
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font ?? NSFont.preferredFont(forTextStyle: .body),
      .foregroundColor: NSColor.placeholderTextColor,
    ]
    let origin = NSPoint(
      x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
      y: textContainerInset.height)
    (placeholder as NSString).draw(at: origin, withAttributes: attributes)
  }
}
