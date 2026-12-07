import CoreGraphics
import Testing
import UtterCore

/// HUD のパネルを置く場所と、表示中に大きさが変わったときの伸びる向き（REC-03）
struct HUDPanelPlacementTests {
  /// メニューバーと Dock を除いた画面の範囲（原点は左下）
  private let visible = CGRect(x: 0, y: 80, width: 1440, height: 790)
  private let size = CGSize(width: 240, height: 44)

  @Test("上はメニューバーの下の中央に置く")
  func top() {
    let frame = HUDPanelPlacement.initialFrame(size: size, in: visible, placement: .top, inset: 0)
    #expect(frame.midX == visible.midX)
    #expect(frame.maxY == visible.maxY - HUDPanelPlacement.topMargin)
  }

  @Test("下は Dock の上の中央に置く（今までと同じ）")
  func bottom() {
    let frame = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottom, inset: 0)
    #expect(frame.midX == visible.midX)
    #expect(frame.minY == visible.minY + HUDPanelPlacement.edgeMargin)
  }

  @Test("右下の隅は画面の右端に寄せる")
  func bottomTrailing() {
    let frame = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottomTrailing, inset: 0)
    #expect(frame.maxX == visible.maxX - HUDPanelPlacement.trailingMargin)
    #expect(frame.minY == visible.minY + HUDPanelPlacement.edgeMargin)
  }

  @Test("影の余白があるときは外へずらし、中身の位置を余白がないときとそろえる", arguments: HUDPlacement.allCases)
  func insetKeepsContentPosition(placement: HUDPlacement) {
    let inset: CGFloat = 12
    let plain = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: placement, inset: 0)
    let padded = HUDPanelPlacement.initialFrame(
      size: CGSize(width: size.width + 2 * inset, height: size.height + 2 * inset), in: visible,
      placement: placement, inset: inset)
    #expect(padded.insetBy(dx: inset, dy: inset) == plain)
  }

  @Test("上に置いたときは上端を保って下へ伸び、ほかは下端を保って上へ伸びる")
  func growDirection() {
    let taller = CGSize(width: 240, height: 120)
    let top = HUDPanelPlacement.initialFrame(size: size, in: visible, placement: .top, inset: 0)
    let grownTop = HUDPanelPlacement.resizedFrame(top, to: taller, placement: .top)
    #expect(grownTop.maxY == top.maxY)
    #expect(grownTop.midX == top.midX)

    let bottom = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottom, inset: 0)
    let grownBottom = HUDPanelPlacement.resizedFrame(bottom, to: taller, placement: .bottom)
    #expect(grownBottom.minY == bottom.minY)

    let corner = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottomTrailing, inset: 0)
    let grownCorner = HUDPanelPlacement.resizedFrame(
      corner, to: CGSize(width: 320, height: 120), placement: .bottomTrailing)
    #expect(grownCorner.maxX == corner.maxX)
    #expect(grownCorner.minY == corner.minY)
  }
}
