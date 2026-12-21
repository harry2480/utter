import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 翻訳ウィンドウ・気軽に聞くで使う、操作できる浮動パネルの土台（#438）。
///
/// 気軽に聞くは選択範囲の近くに、翻訳ウィンドウは画面の中央に決まった大きさで出す（TRN-14）。
/// 録音の HUD（マウスを無視する）や Edit Mode のパネル（キー入力を受けない）と違い、前面のアプリを切り替えずに
/// （nonactivating）キー入力を受ける。選択範囲の近くか画面の上中央に出す（`FloatingPanelPlacement`）。
/// - Esc で閉じる。ただし日本語入力の変換中（未確定の文字がある間）の Esc は入力メソッドに渡し、閉じない
/// - ライト・ダークはシステムの外観に従う（中身は SwiftUI の意味の色・素材を使う）
/// - 閉じたら中身を外す（訳案・回答をパネルに残さない）
/// - 窓の閉じる・最小化・最大化のボタンは出さない（気軽に聞くは閉じるボタンを中身に置く。どちらも Esc で閉じる）
/// - 外（ほかのアプリの窓など）を押したら、ふつうの窓の高さに下げ、押した窓の後ろへ回す（閉じない）。
///   パネルを押すか `bringToFront()` で、また最前面に浮かべる。
///   ショートカット（fn+J など）で開いたときは utter が前面のアプリにならないため、前面のアプリの窓を押しても
///   パネルはキー入力を外れた知らせ（`resignKey`）を受けない。そのため、ほかのアプリへの押下も見張って下げる（`lowersOnOutsideClick`。気軽に聞くは見張らない）
@MainActor
final class InteractivePanel: NSPanel {
  /// 閉じたとき（Esc・閉じるボタン・`close()`）に1回呼ぶ
  var onClose: (() -> Void)?
  /// Esc（変換中を除く）を押したときに呼ぶ。設定しなければ閉じる。気軽に聞くは、履歴を閉じる・回答を止める・閉じるを順に選ぶ
  var onEscape: (() -> Void)?
  /// ほかのアプリへの押下の見張り（`NSEvent` のグローバルな監視）。出している間だけ置く。
  /// マウスの押下の監視にはアクセシビリティの許可は要らない。押した位置だけを使い、どのアプリを押したかは読まない
  private var outsideClickMonitor: Any?
  /// ほかのアプリへの押下を見張って後ろへ回すか。気軽に聞くは、前面のアプリで文を選び直して添えるため、浮いたままにする
  private let lowersOnOutsideClick: Bool

  init(title: String, lowersOnOutsideClick: Bool = true) {
    self.lowersOnOutsideClick = lowersOnOutsideClick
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

  /// 外を押して後ろへ下がっているか
  var isLowered: Bool { level == Self.loweredLevel }

  /// キー入力を受けている間の高さ（ほかのアプリの窓より上）
  static let raisedLevel = NSWindow.Level.floating
  /// 外を押した後の高さ（ふつうの窓と同じ。押した窓の後ろへ回る）
  static let loweredLevel = NSWindow.Level.normal

  override func becomeKey() {
    super.becomeKey()
    level = Self.raisedLevel
  }

  override func resignKey() {
    super.resignKey()
    // 閉じるときは下げない（閉じた後に開き直すと `present` で浮かべる）。
    // 気軽に聞くは、ほかのアプリへ切り替えて文を選び直す間も浮かべたままにする
    guard isVisible, lowersOnOutsideClick else { return }
    level = Self.loweredLevel
  }

  /// 後ろへ下がっていれば最前面に浮かべ、キー入力を受ける。下がっていなければ何もしない。浮かべたら `true`
  @discardableResult
  func bringToFront() -> Bool {
    guard isVisible, isLowered else { return false }
    level = Self.raisedLevel
    makeKeyAndOrderFront(nil)
    return true
  }

  /// ほかのアプリの窓を押した（`point` は AppKit の画面座標）。浮かんでいれば、ふつうの窓の高さに下げ、押した窓の後ろへ回す
  func lowerForOutsideClick(at point: CGPoint) {
    guard isVisible, !isLowered, !frame.contains(point) else { return }
    level = Self.loweredLevel
    // 高さを下げただけでは、ふつうの窓の中でいちばん手前に残るため、押した窓のすぐ後ろへ回す
    let clicked = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
    // utter が前面のアプリでないときはキー入力を受けたままになっているため、一度外してキーを手放す。
    // 手放さないと、ショートカット・押し直しで浮かべても、すでにキーとしてキー入力を取り直さないことがある
    if isKeyWindow { orderOut(nil) }
    if clicked > 0, clicked != windowNumber {
      order(.below, relativeTo: clicked)
    } else {
      orderBack(nil)
    }
  }

  private func startWatchingOutsideClicks() {
    guard lowersOnOutsideClick, outsideClickMonitor == nil else { return }
    // グローバルな監視は、ほかのアプリへ届く出来事だけを、メインスレッドで知らせる
    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      // 知らせは遅れて届くため、今のポインタの位置ではなく押した位置を使う（窓のない出来事の位置は画面座標）
      let point =
        event.window.map { $0.convertPoint(toScreen: event.locationInWindow) }
        ?? event.locationInWindow
      MainActor.assumeIsolated {
        self?.lowerForOutsideClick(at: point)
      }
    }
  }

  private func stopWatchingOutsideClicks() {
    if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    outsideClickMonitor = nil
  }

  /// 中身を置き換えて、`anchor`（AppKit の画面座標の選択範囲。分からなければ `nil`）の近くに出し、キー入力を受ける
  func present(_ content: some View, anchor: CGRect?) {
    let hosting = NSHostingView(rootView: AnyView(content.background(.regularMaterial)))
    contentView = hosting
    let size = hosting.fittingSize
    let screens = NSScreen.screens.map(\.visibleFrame)
    let fallback = mouseScreenFrame
    setFrame(
      FloatingPanelPlacement.frame(
        size: size, anchor: anchor, screens: screens, fallbackScreen: fallback),
      display: true)
    level = Self.raisedLevel
    makeKeyAndOrderFront(nil)
    startWatchingOutsideClicks()
  }

  /// 中身を置き換えて、`size` の大きさでマウスのある画面の中央に出し、キー入力を受ける（翻訳ウィンドウ, TRN-14）。
  /// 中身は窓の大きさに合わせて伸び縮みさせる（画面より小さい画面では、画面に収まるまで縮める）
  func present(_ content: some View, size: CGSize) {
    let hosting = NSHostingView(rootView: AnyView(content))
    // 中身の大きさで窓の大きさを決めない（窓の大きさはここで決める）
    hosting.sizingOptions = []
    contentView = hosting
    setFrame(FloatingPanelPlacement.centered(size: size, in: mouseScreenFrame), display: true)
    level = Self.raisedLevel
    makeKeyAndOrderFront(nil)
    startWatchingOutsideClicks()
  }

  /// マウスのある画面の、Dock・メニューバーを除いた範囲
  private var mouseScreenFrame: CGRect {
    let mouse = NSEvent.mouseLocation
    return (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?
      .visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? .zero
  }

  override func sendEvent(_ event: NSEvent) {
    // 下がっているパネルを押したら、また浮かべる。外の押下で下げたときはキー入力を受けたままのことがあり、
    // そのときは `becomeKey` が呼ばれないため、ここで浮かべる
    if isLowered, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
      level = Self.raisedLevel
      orderFront(nil)
    }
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
    stopWatchingOutsideClicks()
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
