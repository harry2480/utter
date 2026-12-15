import AppKit
import Observation
import SwiftUI
import UtterAI
import UtterText

/// 翻訳パネルの操作。押したボタン・キーから `TranslationController` を呼ぶ
@MainActor
struct TranslationPanelActions {
  var select: (TranslationTone) -> Void
  var selectNext: () -> Void
  var copy: () -> Void
  var replace: () -> Void
  var undo: () -> Void
  var retry: () -> Void
  var chooseTarget: (TextLanguage) -> Void
  /// 訳案を読み上げる・読み上げを止める（#443）
  var speak: (TranslationTone) -> Void
  /// チップで言い直す（#442）
  var adjust: (TranslationAdjustment) -> Void
  /// 訳案の戻し訳を出す・隠す（#442）
  var backTranslate: (TranslationTone) -> Void
  /// 「@」で状況を決めて訳し直す。上限を超えて送らなかったら `false`（#442）
  var applySituation: (String) -> Bool
  /// 状況を外して訳し直す（#442）
  var clearSituation: () -> Void
  /// 候補に出す直近の状況を読み直す（状況の入力欄を開くとき, #442）
  var refreshSituations: () -> Void
  var openSettings: (PanelSettingsDestination) -> Void
  var close: () -> Void
}

/// 翻訳パネル・通知・退避の表示（`TranslationPresenting`, #441）。
///
/// パネルは前面のアプリを切り替えずにキー入力を受ける `InteractivePanel` で、選択範囲の近く（読めなければ画面の上中央）に出す。
/// 通知はフォーカスを奪わない小さなパネルに数秒出す。置き換え・元に戻すをしなかった文字列は、挿入と同じ退避のパネルに出す。
/// 閉じたら中身を外す（訳案をパネルに残さない）。原文・訳案はログに出さない（TRN-11）。
@MainActor
final class TranslationPanel: TranslationPresenting {
  /// パネルの操作。組み立てで `TranslationController` につなぐ
  var actions: TranslationPanelActions?
  /// パネルを Esc・閉じるボタンで閉じたときに呼ぶ
  var onClose: (() -> Void)?

  private let fallback: InsertionPreviewPanel
  /// 選択範囲の位置を読む専用のアダプター。位置を取るために入力欄を記録すると記録済みの ID が入れ替わるため、
  /// 送信・置き換えに使うアダプター（`TranslationCoordinator` の `inspector`）とは分ける
  private let target = AccessibilityInsertionTarget()
  private let pasteboard: NSPasteboard
  private let model = TranslationPanelModel()
  private var panel: InteractivePanel?
  private var noticePanel: NSPanel?
  private var noticeDismissal: Task<Void, Never>?

  static let noticeDuration: Duration = .seconds(4)

  init(
    fallback: InsertionPreviewPanel, pasteboard: NSPasteboard = .general
  ) {
    self.fallback = fallback
    self.pasteboard = pasteboard
  }

  func showPanel(_ content: TranslationPanelContent) {
    model.content = content
    if let panel, panel.isVisible { return }
    let panel = InteractivePanel(title: "utter — 翻訳")
    panel.onClose = { [weak self] in
      self?.model.content = nil
      self?.model.isEditingSituation = false
      self?.panel = nil
      self?.onClose?()
    }
    // パネルは Esc を SwiftUI より先に受けるため、状況を打っている間は入力をやめるだけにする（日本語入力の変換中の Esc はパネルが渡す）
    panel.onEscape = { [weak self, weak panel] in
      if self?.model.cancelSituationEditing() != true { panel?.close() }
    }
    model.isEditingSituation = false
    self.panel = panel
    panel.present(
      TranslationPanelView(model: model, actions: actions ?? Self.inactiveActions),
      anchor: selectionAnchor())
  }

  func bringPanelToFront() -> Bool {
    panel?.bringToFront() ?? false
  }

  func dismissPanel() {
    guard let panel else { return }
    // 閉じる操作から呼ばれたときに、もう一度 `onClose` を呼ばない
    panel.onClose = nil
    self.panel = nil
    panel.close()
    model.content = nil
    model.isEditingSituation = false
  }

  func showNotice(_ notice: TranslationNotice) {
    let panel = noticePanel ?? Self.makeNoticePanel()
    panel.contentView = NSHostingView(
      rootView: Text(TranslationMessage.text(for: notice))
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(minWidth: 320, alignment: .leading))
    if noticePanel == nil {
      panel.center()
      noticePanel = panel
    }
    panel.orderFrontRegardless()
    noticeDismissal?.cancel()
    noticeDismissal = Task { [weak self] in
      try? await Task.sleep(for: Self.noticeDuration)
      guard !Task.isCancelled else { return }
      self?.noticePanel?.orderOut(nil)
    }
  }

  func showFallback(text: String, cause: SelectionReplacementFailure) {
    fallback.showPreview(text: text, message: TranslationMessage.text(for: cause))
  }

  func copy(_ text: String) -> Bool {
    // 挿入の退避と同じく、クリップボードの履歴アプリに残さない印を付ける
    let item = NSPasteboardItem()
    item.setString(text, forType: .string)
    for marker in ClipboardMarker.all {
      item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
    }
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }

  /// 選択範囲の画面上の位置（AppKit の座標）。読めなければ `nil`（画面の上中央に出す）
  private func selectionAnchor() -> CGRect? {
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    return target.recordTarget()
      .flatMap { target.selectionBounds(of: $0) }
      .map {
        FloatingPanelPlacement.appKitRect(fromAccessibility: $0, primaryScreenHeight: primaryHeight)
      }
  }

  private static let inactiveActions = TranslationPanelActions(
    select: { _ in }, selectNext: {}, copy: {}, replace: {}, undo: {}, retry: {},
    chooseTarget: { _ in }, speak: { _ in }, adjust: { _ in }, backTranslate: { _ in },
    applySituation: { _ in false }, clearSituation: {}, refreshSituations: {},
    openSettings: { _ in }, close: {})

  private static func makeNoticePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: NSSize(width: 360, height: 96)),
      styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
      backing: .buffered, defer: true)
    panel.title = "utter — 翻訳"
    panel.hideStandardWindowButtons()
    panel.isFloatingPanel = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    return panel
  }
}
