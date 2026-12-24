import AppKit
import UtterCore

/// HUD を載せる非アクティブ化パネル（REC-03）。
///
/// 表示してもアプリをアクティブにせず、キーウィンドウにもならないため、入力先アプリのフォーカスを奪わない。
/// クリックも受けずに下のウィンドウへ通す（処理中のキャンセルのボタンだけ、重ねた `HUDCancelPanel` が受ける）。全 Space とフルスクリーンのアプリの上にも表示する。
/// 録音中・認識中・整形中は設定の場所（`HUDPlacement`。既定は上中央）に、挿入中・入力完了・失敗・通知は上中央（メニューバーの下）に出し、
/// 入れた文字（入力欄の多い画面の下側）と重ならないようにする。上に置くときは、メニューバーを自動で隠していてもノッチの下に置く。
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
  /// 表示中に場所が変わったとき（挿入を始めて上へ移すとき・入力完了を残している間に次の録音を始めて設定の場所へ戻すとき）は、
  /// 今パネルが載っている画面（分からなければマウスポインターのある画面）のまま置き直す。
  /// `visibleFrame` とノッチの高さ（`safeAreaInsets.top`）を使うため、Dock・メニューバー・ノッチには重ならない（`HUDPanelPlacement.area`）。
  /// 右下の隅では、画面の隅に出ているペットの枠（`cornerPet`）と重なるならその上へずらす。表示中も内容の更新のたびに見直し、
  /// HUD が伸びたとき・ペットを動かしたときにも避ける（`HUDPanelPlacement.updatedFrame`）。
  func present(placement: HUDPlacement, inset: CGFloat = 0, cornerPet: CGRect? = nil) {
    guard let contentView else { return }
    let size = HUDPanelPlacement.panelSize(fitting: contentView.fittingSize)
    defer { currentPlacement = placement }
    if isVisible, placement != currentPlacement {
      let area = (screen ?? Self.screenUnderPointer()).map(Self.area(of:)) ?? .zero
      setFrame(
        HUDPanelPlacement.initialFrame(
          size: size, in: area, placement: placement, inset: inset, cornerPet: cornerPet),
        display: true)
      invalidateShadow()
    } else if isVisible {
      let next = HUDPanelPlacement.updatedFrame(
        frame, to: size, in: screen.map(Self.area(of:)), placement: placement, inset: inset,
        cornerPet: cornerPet)
      // 経過時間・レベルメーターの更新では大きさもペットの位置も変わらないため、置き直さない
      guard next != frame else { return }
      setFrame(next, display: true)
      // 透明な枠なしウィンドウの影は中身の形から作るため、大きさが変わったら描き直す
      invalidateShadow()
    } else {
      let area = Self.screenUnderPointer().map(Self.area(of:)) ?? .zero
      setFrame(
        HUDPanelPlacement.initialFrame(
          size: size, in: area, placement: placement, inset: inset, cornerPet: cornerPet),
        display: true)
      // アプリをアクティブにせずに前面へ出す
      orderFrontRegardless()
    }
  }

  /// HUD を置ける範囲（メニューバー・ノッチ・Dock を除く）
  private static func area(of screen: NSScreen) -> CGRect {
    HUDPanelPlacement.area(
      screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
      safeAreaTop: screen.safeAreaInsets.top)
  }

  private static func screenUnderPointer() -> NSScreen? {
    let location = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) } ?? NSScreen.main
  }
}
