import AppKit
import Foundation
import Observation
import SwiftUI
import UtterAI

/// 聞くパネルの操作。押したボタン・キーから `AskCoordinator` を呼ぶ
@MainActor
struct AskPanelActions {
  /// 質問を送る。送ったら `true`（入力欄を空にする）
  var ask: (String) -> Bool
  /// よく使う質問のボタン（ASK-12）。その質問を添えた文と一緒にすぐ送る（入力欄は消さない）
  var askQuick: (AskQuickQuestion) -> Void
  var attachSelection: () -> Void
  var attachClipboard: () -> Void
  var removeAttachment: (AskAttachment.Kind) -> Void
  /// 添えた選択テキストで翻訳を始める（ASK-09, #447）
  var translateSelection: () -> Void
  var retry: () -> Void
  var stop: () -> Void
  var copy: (Int) -> Void
  var insert: (Int) -> Void
  var openHistory: () -> Void
  var searchHistory: (String) -> Void
  var closeHistory: () -> Void
  var reopen: (UUID) -> Void
  var removeHistory: (UUID) -> Void
  var openSettings: (PanelSettingsDestination) -> Void
  var close: () -> Void
}

/// 聞くパネルに出す内容。パネルを開いたまま中身だけを差し替える
@MainActor
@Observable
final class AskPanelModel {
  var content: AskPanelContent?
}

/// 聞くパネル・通知の表示（`AskPresenting`, #446）。
///
/// パネルは前面のアプリを切り替えずにキー入力を受ける `InteractivePanel` で、画面の上中央に出す。
/// Esc は `AskCoordinator.escape()` に渡し、履歴を閉じる・回答を止める・閉じるを順に選ぶ（日本語の変換中の Esc は入力メソッドへ渡す）。
/// 通知はフォーカスを奪わない小さなパネルに数秒出す。閉じたら中身を外す（回答をパネルに残さない）。
/// 質問・回答・添えた文はログに出さない（ASK-10）
@MainActor
final class AskPanel: AskPresenting {
  /// パネルの操作。組み立てで `AskCoordinator` につなぐ
  var actions: AskPanelActions?
  /// Esc を押したとき（変換中を除く）に呼ぶ
  var onEscape: (() -> Void)?
  /// パネルを閉じるボタンで閉じたときに呼ぶ
  var onClose: (() -> Void)?

  private let pasteboard: NSPasteboard
  private let model = AskPanelModel()
  private var panel: InteractivePanel?
  private var noticePanel: NSPanel?
  private var noticeDismissal: Task<Void, Never>?

  static let noticeDuration: Duration = .seconds(4)

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
  }

  func showPanel(_ content: AskPanelContent) {
    model.content = content
    if let panel, panel.isVisible { return }
    // 前面のアプリで文を選び直して「選択を添える」を押せるよう、ほかのアプリを押しても後ろへ回さない
    let panel = InteractivePanel(title: "utter — 聞く", lowersOnOutsideClick: false)
    panel.onClose = { [weak self] in
      self?.model.content = nil
      self?.panel = nil
      self?.onClose?()
    }
    panel.onEscape = { [weak self] in self?.onEscape?() }
    self.panel = panel
    // 選択範囲の近くではなく、画面の上中央に出す（打つための窓のため）
    panel.present(AskPanelView(model: model, actions: actions ?? Self.inactiveActions), anchor: nil)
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
  }

  func showNotice(_ notice: AskNotice) {
    let panel = noticePanel ?? Self.makeNoticePanel()
    panel.contentView = NSHostingView(
      rootView: Text(AskMessage.text(for: notice))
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

  private static let inactiveActions = AskPanelActions(
    ask: { _ in false }, askQuick: { _ in }, attachSelection: {}, attachClipboard: {},
    removeAttachment: { _ in },
    translateSelection: {},
    retry: {}, stop: {}, copy: { _ in }, insert: { _ in }, openHistory: {},
    searchHistory: { _ in }, closeHistory: {}, reopen: { _ in }, removeHistory: { _ in },
    openSettings: { _ in }, close: {})

  private static func makeNoticePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: NSSize(width: 360, height: 96)),
      styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
      backing: .buffered, defer: true)
    panel.title = "utter — 聞く"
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
