import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 翻訳・気軽に聞くで使う、操作できる浮動パネルの土台（#438）。
///
/// 録音の HUD（マウスを無視する）や Edit Mode のパネル（キー入力を受けない）と違い、前面のアプリを切り替えずに
/// （nonactivating）キー入力を受ける。選択範囲の近くか画面の上中央に出す（`FloatingPanelPlacement`）。
/// - Esc で閉じる。ただし日本語入力の変換中（未確定の文字がある間）の Esc は入力メソッドに渡し、閉じない
/// - ライト・ダークはシステムの外観に従う（中身は SwiftUI の意味の色・素材を使う）
/// - 閉じたら中身を外す（訳案・回答をパネルに残さない）
/// - 窓の閉じる・最小化・最大化のボタンは出さない（閉じるボタンは中身に置き、Esc でも閉じる）
@MainActor
final class InteractivePanel: NSPanel {
  /// 閉じたとき（Esc・閉じるボタン・`close()`）に1回呼ぶ
  var onClose: (() -> Void)?
  /// Esc（変換中を除く）を押したときに呼ぶ。設定しなければ閉じる。気軽に聞くは、履歴を閉じる・回答を止める・閉じるを順に選ぶ
  var onEscape: (() -> Void)?

  init(title: String) {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 160),
      styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView],
      backing: .buffered, defer: true)
    self.title = title
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    hideStandardWindowButtons()
    isFloatingPanel = true
    level = .floating
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = false
    isMovableByWindowBackground = true
    isReleasedWhenClosed = false
    animationBehavior = .utilityWindow
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
  }

  // nonactivating のまま、パネルの入力欄にキー入力を受ける
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  /// 中身を置き換えて、`anchor`（AppKit の画面座標の選択範囲。分からなければ `nil`）の近くに出し、キー入力を受ける
  func present(_ content: some View, anchor: CGRect?) {
    let hosting = NSHostingView(rootView: AnyView(content.background(.regularMaterial)))
    contentView = hosting
    let size = hosting.fittingSize
    let screens = NSScreen.screens.map(\.visibleFrame)
    let mouse = NSEvent.mouseLocation
    let fallback =
      (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?
      .visibleFrame ?? screens.first ?? .zero
    setFrame(
      FloatingPanelPlacement.frame(
        size: size, anchor: anchor, screens: screens, fallbackScreen: fallback),
      display: true)
    makeKeyAndOrderFront(nil)
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown,
      Self.closesOnKey(
        keyCode: event.keyCode, modifiers: event.modifierFlags,
        hasMarkedText: (firstResponder as? NSTextInputClient)?.hasMarkedText() ?? false)
    {
      if let onEscape {
        onEscape()
      } else {
        close()
      }
      return
    }
    super.sendEvent(event)
  }

  override func close() {
    let wasVisible = isVisible || contentView != nil
    super.close()
    contentView = nil
    if wasVisible { onClose?() }
  }

  /// Esc（修飾キーなし）で閉じるか。日本語入力の変換中（未確定の文字がある）の Esc は入力メソッドの取り消しに使うため閉じない
  nonisolated static func closesOnKey(
    keyCode: UInt16, modifiers: NSEvent.ModifierFlags, hasMarkedText: Bool
  ) -> Bool {
    let relevant = modifiers.intersection([.command, .option, .control, .shift])
    return keyCode == UInt16(kVK_Escape) && relevant.isEmpty && !hasMarkedText
  }
}

extension NSWindow {
  /// 窓の左上の閉じる・最小化・最大化のボタンを隠す（翻訳・気軽に聞くのパネルと通知）。`close()` と Esc では閉じられる
  func hideStandardWindowButtons() {
    for kind in Self.standardButtonKinds {
      standardWindowButton(kind)?.isHidden = true
    }
  }

  static let standardButtonKinds: [NSWindow.ButtonType] = [
    .closeButton, .miniaturizeButton, .zoomButton,
  ]
}
