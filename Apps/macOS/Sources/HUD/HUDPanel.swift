import AppKit
import UtterCore

/// HUD を載せる非アクティブ化パネル（REC-03）。
///
/// 表示してもアプリをアクティブにせず、キーウィンドウにもならないため、入力先アプリのフォーカスを奪わない。
/// クリックも受けずに下のウィンドウへ通す。全 Space とフルスクリーンのアプリの上にも表示する。
/// 録音中・認識中・整形中は設定の場所（`HUDPlacement`。既定は下中央）に、挿入中・入力完了・失敗・通知は上中央（メニューバーの下）に出し、
/// 入れた文字（入力欄の多い画面の下側）と重ならないようにする。
final class HUDPanel: NSPanel {
  convenience init() {
    self.init(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: true
    )
    isFloatingPanel = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    ignoresMouseEvents = true
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isReleasedWhenClosed = false
    animationBehavior = .utilityWindow
  }

  /// 今置いている場所。表示中に場所が変わったかを見る
  private var currentPlacement: HUDPlacement?

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  /// `contentView` の大きさに合わせて表示する。
  ///
  /// 表示を始めるときはマウスポインターのある画面の、指定の場所に置く。中身の四辺に影の余白（`inset`）があるときは、
  /// その分だけ外へずらして、中身の位置を余白がないときとそろえる（#320）。表示中は、伸びる側の反対の端を保ったまま
  /// 大きさだけ変え（上に置くときは上端を保って下へ、ほかは下端を保って上へ伸び縮みする）、内容の更新のたびに別の画面へ移らないようにする。
  /// 表示中に場所が変わったとき（挿入を始めて上へ移すとき・次の録音で戻すとき）は、今の画面のまま置き直す。
  /// `visibleFrame` を使うため、Dock とメニューバーには重ならない。
  func present(placement: HUDPlacement, inset: CGFloat = 0) {
    guard let contentView else { return }
    let size = contentView.fittingSize
    defer { currentPlacement = placement }
    if isVisible, placement != currentPlacement {
      let visibleFrame = screen?.visibleFrame ?? Self.screenUnderPointer()?.visibleFrame ?? .zero
      setFrame(
        HUDPanelPlacement.initialFrame(
          size: size, in: visibleFrame, placement: placement, inset: inset),
        display: true)
      invalidateShadow()
    } else if isVisible {
      let next = HUDPanelPlacement.resizedFrame(frame, to: size, placement: placement)
      // 経過時間・レベルメーターの更新では大きさが変わらないため、置き直さない
      guard next != frame else { return }
      setFrame(next, display: true)
      // 透明な枠なしウィンドウの影は中身の形から作るため、大きさが変わったら描き直す
      invalidateShadow()
    } else {
      let visibleFrame = Self.screenUnderPointer()?.visibleFrame ?? .zero
      setFrame(
        HUDPanelPlacement.initialFrame(
          size: size, in: visibleFrame, placement: placement, inset: inset),
        display: true)
      // アプリをアクティブにせずに前面へ出す
      orderFrontRegardless()
    }
  }

  private static func screenUnderPointer() -> NSScreen? {
    let location = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) } ?? NSScreen.main
  }
}
