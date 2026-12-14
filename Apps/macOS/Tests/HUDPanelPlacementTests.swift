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

  @Test("右下の隅は、画面の隅のペット（動かしていない右下）と重なるならペットの上へずらす", arguments: PetSize.allCases)
  func bottomTrailingAvoidsCornerPet(petSize: PetSize) {
    let pet = PetCornerPlacement.frame(size: petSize.footprint, in: visible)
    for inset in [CGFloat(0), 12] {
      let padded = CGSize(width: size.width + 2 * inset, height: size.height + 2 * inset)
      let frame = HUDPanelPlacement.initialFrame(
        size: padded, in: visible, placement: .bottomTrailing, inset: inset, cornerPet: pet)
      let content = frame.insetBy(dx: inset, dy: inset)
      #expect(!content.intersects(pet))
      #expect(content.minY == pet.maxY + HUDPanelPlacement.petSpacing)
      #expect(content.maxX == visible.maxX - HUDPanelPlacement.trailingMargin)
    }
  }

  @Test("右下の隅は、表示中に上へ伸びてペットと重なるならペットの上へずらし、ペットが離れたら Dock の上へ戻す")
  func bottomTrailingReavoidsCornerPetWhileShown() {
    // HUD の少し上にいるペット。短い HUD とは重ならない
    let pet = CGRect(x: visible.maxX - 120, y: visible.minY + 120, width: 60, height: 60)
    let short = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottomTrailing, inset: 0, cornerPet: pet)
    #expect(short.minY == visible.minY + HUDPanelPlacement.edgeMargin)

    let taller = CGSize(width: size.width, height: 140)
    let grown = HUDPanelPlacement.updatedFrame(
      short, to: taller, in: visible, placement: .bottomTrailing, inset: 0, cornerPet: pet)
    #expect(!grown.intersects(pet))
    #expect(grown.minY == pet.maxY + HUDPanelPlacement.petSpacing)
    #expect(grown.maxX == short.maxX)

    // ペットを左へ動かした・隠した後は元の高さへ戻る
    let movedPet = pet.offsetBy(dx: -600, dy: 0)
    for next in [movedPet, nil] {
      let back = HUDPanelPlacement.updatedFrame(
        grown, to: taller, in: visible, placement: .bottomTrailing, inset: 0, cornerPet: next)
      #expect(back.minY == visible.minY + HUDPanelPlacement.edgeMargin)
    }
    // 表示中にペットを HUD の場所へ動かしたら、その上へずらす
    let cornerPet = PetCornerPlacement.frame(size: PetSize.large.footprint, in: visible)
    let lifted = HUDPanelPlacement.updatedFrame(
      short, to: size, in: visible, placement: .bottomTrailing, inset: 0, cornerPet: cornerPet)
    #expect(lifted.minY == cornerPet.maxY + HUDPanelPlacement.petSpacing)
  }

  @Test("表示中の更新は、画面が分からないときだけ今の枠を基準に大きさを変える")
  func updatedFrameWithoutScreenKeepsEdge() {
    let pet = PetCornerPlacement.frame(size: PetSize.large.footprint, in: visible)
    let taller = CGSize(width: size.width, height: 140)
    for placement in HUDPlacement.allCases {
      let frame = HUDPanelPlacement.initialFrame(
        size: size, in: visible, placement: placement, inset: 0)
      #expect(
        HUDPanelPlacement.updatedFrame(
          frame, to: taller, in: nil, placement: placement, inset: 0, cornerPet: pet)
          == HUDPanelPlacement.resizedFrame(frame, to: taller, placement: placement))
    }
  }

  @Test("表示中の更新は、画面が分かれば今の枠がずれていても画面の端から置き直し、上下へずれていかない")
  func updatedFrameDoesNotDrift() {
    let taller = CGSize(width: size.width, height: 140)
    for placement in HUDPlacement.allCases {
      let start = HUDPanelPlacement.initialFrame(
        size: size, in: visible, placement: placement, inset: 0)
      // AppKit がウインドウを直して、今の枠が少し上へずれた
      let drifted = start.offsetBy(dx: 0, dy: 0.5)
      #expect(
        HUDPanelPlacement.updatedFrame(
          drifted, to: size, in: visible, placement: placement, inset: 0, cornerPet: nil)
          == start)
      #expect(
        HUDPanelPlacement.updatedFrame(
          drifted, to: taller, in: visible, placement: placement, inset: 0, cornerPet: nil)
          == HUDPanelPlacement.initialFrame(
            size: taller, in: visible, placement: placement, inset: 0))
    }
  }

  @Test("中身の大きさの端数は、整数に切り上げてウインドウの大きさにする")
  func panelSizeRoundsUp() {
    #expect(
      HUDPanelPlacement.panelSize(fitting: CGSize(width: 240.3, height: 44.6))
        == CGSize(width: 241, height: 45))
    #expect(HUDPanelPlacement.panelSize(fitting: size) == size)
  }

  @Test("画面の隅のペットと重ならないとき・右下の隅以外では、ペットを避けずに置く")
  func cornerPetIgnoredWhenApart() {
    let farPet = CGRect(x: 100, y: 400, width: 60, height: 60)
    let corner = HUDPanelPlacement.initialFrame(
      size: size, in: visible, placement: .bottomTrailing, inset: 0, cornerPet: farPet)
    #expect(corner.minY == visible.minY + HUDPanelPlacement.edgeMargin)

    let pet = PetCornerPlacement.frame(size: PetSize.large.footprint, in: visible)
    for placement in [HUDPlacement.top, .bottom] {
      #expect(
        HUDPanelPlacement.initialFrame(
          size: size, in: visible, placement: placement, inset: 0, cornerPet: pet)
          == HUDPanelPlacement.initialFrame(
            size: size, in: visible, placement: placement, inset: 0))
    }
  }

  @Test("HUD の横のペットを出しても、右下の隅のカプセルの右端は画面の右端から決まった間隔", arguments: PetSize.allCases)
  func bottomTrailingWithPetColumn(petSize: PetSize) {
    let pet = HUDPet(kind: .cat, size: petSize)
    let inset = CGFloat(HUDPet.shadowInset)
    let panel = HUDPanelPlacement.initialFrame(
      size: pet.panelSize(hud: size, placement: .bottomTrailing), in: visible,
      placement: .bottomTrailing, inset: inset)
    // カプセルはパネルの影の余白とペットの列の内側、右の余白（右下の隅は 0）の左
    let capsuleMaxX =
      panel.maxX - inset - CGFloat(pet.trailingWidth(placement: .bottomTrailing))
    let capsuleMinX = panel.minX + inset + CGFloat(pet.columnWidth)
    #expect(capsuleMaxX == visible.maxX - HUDPanelPlacement.trailingMargin)
    #expect(capsuleMaxX - capsuleMinX == size.width)

    // 下中央はペットの列と同じ幅を右にも取るため、カプセルは画面の中央のまま
    let centered = HUDPanelPlacement.initialFrame(
      size: pet.panelSize(hud: size, placement: .bottom), in: visible, placement: .bottom,
      inset: inset)
    let centeredMinX = centered.minX + inset + CGFloat(pet.columnWidth)
    #expect(centeredMinX + size.width / 2 == visible.midX)
  }

  /// ノッチのある 14 インチの画面（原点は左下。メニューバーとノッチの高さ 32pt を仮に置く）
  private let notchScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
  private let notchHeight: CGFloat = 32

  @Test("メニューバーを自動で隠していても、ノッチのある画面では上の HUD をノッチの下に置く")
  func areaBelowNotchWhenMenuBarHidden() {
    // メニューバーを隠すと visibleFrame の上端が画面の上端と同じになる
    let visibleFrame = CGRect(x: 0, y: 80, width: 1512, height: 902)
    let area = HUDPanelPlacement.area(
      screenFrame: notchScreen, visibleFrame: visibleFrame, safeAreaTop: notchHeight)
    #expect(area.maxY == notchScreen.maxY - notchHeight)
    #expect(area.minY == visibleFrame.minY)
    #expect(area.minX == visibleFrame.minX && area.maxX == visibleFrame.maxX)

    let frame = HUDPanelPlacement.initialFrame(size: size, in: area, placement: .top, inset: 0)
    #expect(frame.maxY == notchScreen.maxY - notchHeight - HUDPanelPlacement.topMargin)
  }

  @Test("メニューバーを出しているとき・ノッチのない画面では、visibleFrame の上端をそのまま使う")
  func areaUsesVisibleFrameOtherwise() {
    // メニューバー（37pt）がノッチより高い
    let withMenuBar = CGRect(x: 0, y: 80, width: 1512, height: 865)
    #expect(
      HUDPanelPlacement.area(
        screenFrame: notchScreen, visibleFrame: withMenuBar, safeAreaTop: notchHeight)
        == withMenuBar)
    // ノッチがなく、メニューバーを隠している
    let hidden = CGRect(x: 0, y: 80, width: 1512, height: 902)
    #expect(
      HUDPanelPlacement.area(screenFrame: notchScreen, visibleFrame: hidden, safeAreaTop: 0)
        == hidden)
  }
}
