import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 聞くパネルの質問の入力欄（ASK-01）。
///
/// Enter で送り、⌘Enter で改行する。⌘↑ で履歴を開く。日本語入力の変換中（未確定の文字がある間）の Enter は入力メソッドの確定に使い、送らない。
/// SwiftUI の `TextField` では変換の確定の Enter と送る Enter を区別できないため、`NSTextView` で受ける。
/// 翻訳ウィンドウの「@」の状況の入力（#442。改行は入れず、履歴も開かない）と、
/// 下の「別のテキストを翻訳」の入力欄（TRN-13。Shift+Enter で改行し、フォーカスの有無を知らせる）にも使う
struct AskQuestionFieldView: NSViewRepresentable {
  @Binding var text: String
  var placeholder: String
  var isEnabled: Bool
  /// 読み上げで伝える入力欄の名前
  var accessibilityLabel = "質問"
  /// `newlineModifier`＋Enter で改行を入れるか
  var allowsNewline = true
  /// 改行を入れる修飾キー。聞くパネルは ⌘、翻訳ウィンドウの下の入力欄は Shift（「Enter キーで送信」がオフなら修飾キーなし, TRN-16）
  var newlineModifier: NSEvent.ModifierFlags = .command
  /// 送る修飾キー。既定は修飾キーなし（Enter）。翻訳ウィンドウの下の入力欄で「Enter キーで送信」がオフなら Shift
  var submitModifier: NSEvent.ModifierFlags = []
  /// `submitModifier` のほかに送る修飾キー。翻訳ウィンドウでは、設定によらず ⌘Enter・⌃Enter でも送る
  var extraSubmitModifiers: [NSEvent.ModifierFlags] = []
  /// `newlineModifier` のほかに改行する修飾キー
  var extraNewlineModifiers: [NSEvent.ModifierFlags] = []
  /// 表示されたらすぐフォーカスを移すか
  var focusesOnAppear = true
  /// 値が変わるたびにフォーカスを移す（翻訳ウィンドウの「あたらしく翻訳」）。`nil` なら使わない
  var focusRequest: Int?
  /// 文字の大きさ。`nil` なら本文の大きさ
  var fontSize: CGFloat?
  var onSubmit: () -> Void
  var onHistory: () -> Void = {}
  /// フォーカスを得た・失ったとき
  var onFocusChange: (Bool) -> Void = { _ in }
  /// 画像の貼り付け・ドロップを受ける（翻訳ウィンドウの画像を翻訳, TRN-14）。受けたら `true`。`nil` なら画像を受けない
  var onImage: (@MainActor (NSPasteboard) -> Bool)?

  func makeNSView(context: Context) -> NSScrollView {
    let textView = AskQuestionTextView()
    textView.delegate = context.coordinator
    textView.isRichText = false
    textView.allowsUndo = true
    textView.font = fontSize.map { .systemFont(ofSize: $0) } ?? .preferredFont(forTextStyle: .body)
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
    if focusesOnAppear {
      DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
    }
    context.coordinator.focusRequest = focusRequest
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
    // 翻訳ウィンドウの下の入力欄は、訳す欄と質問を打つ欄で名前が変わる（TRN-17）
    textView.setAccessibilityLabel(accessibilityLabel)
    textView.allowsNewline = allowsNewline
    textView.newlineModifier = newlineModifier
    textView.submitModifier = submitModifier
    textView.extraSubmitModifiers = extraSubmitModifiers
    textView.extraNewlineModifiers = extraNewlineModifiers
    textView.onSubmit = { context.coordinator.parent.onSubmit() }
    textView.onHistory = { context.coordinator.parent.onHistory() }
    textView.onFocusChange = { context.coordinator.parent.onFocusChange($0) }
    if onImage != nil {
      textView.onImage = { context.coordinator.parent.onImage?($0) ?? false }
      textView.registerForDraggedTypes([.fileURL, .png, .tiff])
    } else {
      textView.onImage = nil
    }
    if let focusRequest, focusRequest != context.coordinator.focusRequest {
      context.coordinator.focusRequest = focusRequest
      DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
    }
    textView.needsDisplay = true
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: AskQuestionFieldView
    /// 最後に受けたフォーカスの依頼
    var focusRequest: Int?

    init(parent: AskQuestionFieldView) {
      self.parent = parent
    }

    func textDidChange(_ notification: Notification) {
      guard let textView = notification.object as? NSTextView else { return }
      parent.text = textView.string
    }
  }
}

/// Enter（送る）・⌘Enter または Shift+Enter（改行）・⌘↑ を受ける入力欄。送る・改行する修飾キーは入れ替えられる（TRN-16）
final class AskQuestionTextView: NSTextView {
  var onSubmit: (() -> Void)?
  var onHistory: (() -> Void)?
  var onFocusChange: ((Bool) -> Void)?
  /// 画像の貼り付け・ドロップを受ける。受けたら `true`（文字の貼り付けは通常どおり入れる）
  var onImage: ((NSPasteboard) -> Bool)?
  var placeholder = "" {
    didSet {
      // 案内文が変わったら描き直す（空のときだけ案内文を描くため）
      if placeholder != oldValue { needsDisplay = true }
    }
  }
  var allowsNewline = true
  var newlineModifier: NSEvent.ModifierFlags = .command
  var submitModifier: NSEvent.ModifierFlags = []
  var extraSubmitModifiers: [NSEvent.ModifierFlags] = []
  var extraNewlineModifiers: [NSEvent.ModifierFlags] = []

  /// 画像を受ける欄では、画像だけの貼り付け（クリップボードに撮ったスクリーンショットなど）でも「ペースト」を使えるようにする
  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
    onImage == nil ? super.readablePasteboardTypes : super.readablePasteboardTypes + [.png, .tiff]
  }

  override func paste(_ sender: Any?) {
    if let onImage, onImage(.general) { return }
    super.paste(sender)
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    if onImage != nil, Self.hasImage(sender.draggingPasteboard) { return .copy }
    return super.draggingEntered(sender)
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    if onImage != nil, Self.hasImage(sender.draggingPasteboard) { return .copy }
    return super.draggingUpdated(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    if let onImage, Self.hasImage(sender.draggingPasteboard), onImage(sender.draggingPasteboard) {
      return true
    }
    return super.performDragOperation(sender)
  }

  /// 画像のファイルか、画像の中身が載っているか
  private static func hasImage(_ pasteboard: NSPasteboard) -> Bool {
    if let urls = pasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      urls.contains(where: TranslationImageInput.isImageFile)
    {
      return true
    }
    return pasteboard.availableType(from: [.png, .tiff]) != nil
      && pasteboard.string(forType: .string) == nil
  }

  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { onFocusChange?(true) }
    return became
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned { onFocusChange?(false) }
    return resigned
  }

  override func keyDown(with event: NSEvent) {
    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
    let keyCode = Int(event.keyCode)
    // 変換中のキーは入力メソッドへ渡す（Enter は確定、↑ は候補の選択に使う）
    if hasMarkedText() {
      super.keyDown(with: event)
    } else if keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
      switch AskReturnKey.action(
        modifiers: modifiers, newline: newlineModifier, submit: submitModifier,
        extraSubmit: extraSubmitModifiers, extraNewline: extraNewlineModifiers,
        allowsNewline: allowsNewline)
      {
      case .newline:
        insertNewlineIgnoringFieldEditor(nil)
      case .submit:
        onSubmit?()
      case .passThrough:
        // 改行を入れない入力欄では、ほかの修飾キーの Enter でも改行を入れない
        if allowsNewline { super.keyDown(with: event) }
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
