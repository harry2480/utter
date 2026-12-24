import SwiftUI
import UtterCore

/// 着せ替えのアイテムの絵（PET-08）。ペットと同じ、一辺を 1 とした座標で描く。
/// 着せ替え中は `PetLook.draw` が体を縮めるため、枠は横 -0.09〜1.09、縦 -0.11〜1.07 まで使える
struct PetOutfitPainter {
  let kind: PetKind
  let scale: PetCanvasScale
  /// 頭に乗せる高さ
  let headY: Double

  let ink = UtterTheme.petInk

  init(kind: PetKind, scale: PetCanvasScale, headY: Double) {
    self.kind = kind
    self.scale = scale
    self.headY = headY
  }

  /// 目の高さと、左右の目の間隔の半分。各種類の `PetFace` と合わせる
  private var eyes: (y: Double, offset: Double) {
    switch kind {
    case .cat: (0.45, 0.13)
    case .dog: (0.42, 0.13)
    case .chick: (0.48, 0.12)
    case .slime: (0.6, 0.13)
    case .rabbit: (0.53, 0.13)
    case .fox: (0.45, 0.14)
    case .penguin: (0.42, 0.11)
    case .dragon: (0.43, 0.14)
    case .owl: (0.42, 0.14)
    case .kotodama: (0.47, 0.13)
    case .jelly: (0.58, 0.14)
    case .ghost: (0.45, 0.12)
    case .robot, .starRobot, .monitorRobot, .pinkRobot: (0.46, 0.13)
    }
  }

  /// 体より後ろに描くもの（オーラ・足元・背中）
  func drawBehind(_ outfit: Set<PetItem>, in context: GraphicsContext) {
    drawAura(outfit, in: context)
    for item in PetItem.allCases where outfit.contains(item) {
      switch item {
      case .cushion:
        fill(box(0.06, 0.88, 0.88, 0.16, radius: 0.07), UtterTheme.itemPink, in: context)
      case .cloud:
        for (x, width) in [(0.16, 0.36), (0.84, 0.36), (0.5, 0.6)] {
          fill(oval(x, 0.95, width, 0.2), UtterTheme.itemWhite, in: context)
        }
      case .skateboard:
        for x in [0.22, 0.78] { fill(oval(x, 1.01, 0.1, 0.1), UtterTheme.itemGray, in: context) }
        fill(box(0.04, 0.92, 0.92, 0.07, radius: 0.035), UtterTheme.itemOrange, in: context)
      case .magicCircle:
        for (width, height) in [(1.1, 0.2), (0.86, 0.13)] {
          context.stroke(
            oval(0.5, 0.95, width, height), with: .color(UtterTheme.itemPurple),
            style: scale.lineWidth(0.03))
        }
      case .backpack:
        fill(box(0.12, 0.56, 0.76, 0.36, radius: 0.12), UtterTheme.itemOrange, in: context)
      case .cape:
        fill(
          polygon((0.32, 0.6), (0.68, 0.6), (1.02, 0.98), (-0.02, 0.98)), UtterTheme.itemRed,
          in: context)
      case .butterflyWings:
        for side in [-1.0, 1.0] {
          fill(oval(0.5 + side * 0.4, 0.8, 0.26, 0.26), UtterTheme.itemPink, in: context)
          fill(oval(0.5 + side * 0.39, 0.56, 0.32, 0.36), UtterTheme.itemPurple, in: context)
          fill(oval(0.5 + side * 0.47, 0.52, 0.08, 0.1), UtterTheme.itemYellow, in: context)
        }
      case .angelWings:
        for side in [-1.0, 1.0] {
          for (offset, y, height) in [(0.3, 0.8, 0.22), (0.38, 0.72, 0.28), (0.46, 0.62, 0.36)] {
            fill(oval(0.5 + side * offset, y, 0.2, height), UtterTheme.itemWhite, in: context)
          }
        }
      case .batWings:
        for side in [-1.0, 1.0] {
          fill(
            polygon(
              (0.5 + side * 0.2, 0.66), (0.5 + side * 0.4, 0.42), (0.5 + side * 0.54, 0.5),
              (0.5 + side * 0.54, 0.8), (0.5 + side * 0.47, 0.72), (0.5 + side * 0.41, 0.86),
              (0.5 + side * 0.33, 0.76), (0.5 + side * 0.22, 0.88)), UtterTheme.itemPurple,
            in: context)
        }
      default: break
      }
    }
  }

  /// 体より手前に描くもの
  func drawFront(_ outfit: Set<PetItem>, in context: GraphicsContext) {
    for slot in [PetItem.Slot.back, .feet, .hand, .face, .head] {
      for item in PetItem.allCases where item.slot == slot && outfit.contains(item) {
        switch slot {
        case .back: drawStraps(item, in: context)
        case .feet: drawFlowers(item, in: context)
        case .hand: drawHand(item, in: context)
        case .face: drawFace(item, in: context)
        case .head: drawHead(item, in: context)
        case .color, .clothes, .aura: break
        }
      }
    }
  }

  private func drawStraps(_ item: PetItem, in context: GraphicsContext) {
    switch item {
    case .backpack:
      for x in [0.36, 0.64] {
        line([(x, 0.78), (x, 0.9)], UtterTheme.itemOrange, width: 0.05, in: context)
      }
    case .cape:
      line([(0.34, 0.77), (0.5, 0.82), (0.66, 0.77)], UtterTheme.itemRed, width: 0.04, in: context)
      fill(oval(0.5, 0.82, 0.08, 0.08), UtterTheme.itemYellow, in: context)
    default: break
    }
  }

  private func drawFlowers(_ item: PetItem, in context: GraphicsContext) {
    guard item == .flowerBed else { return }
    fill(box(-0.02, 0.95, 1.04, 0.09, radius: 0.04), UtterTheme.itemGreen, in: context)
    for (index, x) in [0.06, 0.28, 0.5, 0.72, 0.94].enumerated() {
      let color = index.isMultiple(of: 2) ? UtterTheme.itemPink : UtterTheme.itemWhite
      for (dx, dy) in [(-0.035, 0.0), (0.035, 0.0), (0.0, -0.035), (0.0, 0.035)] {
        fill(oval(x + dx, 0.94 + dy, 0.055, 0.055), color, width: 0.01, in: context)
      }
      fill(oval(x, 0.94, 0.045, 0.045), UtterTheme.itemYellow, width: 0.01, in: context)
    }
  }

  private func drawHand(_ item: PetItem, in context: GraphicsContext) {
    switch item {
    case .microphone:
      line([(0.86, 0.92), (0.93, 0.76)], UtterTheme.itemDark, width: 0.06, in: context)
      fill(oval(0.95, 0.7, 0.15, 0.15), UtterTheme.itemGray, in: context)
    case .coffee:
      context.stroke(
        oval(0.99, 0.82, 0.1, 0.1), with: .color(ink), style: scale.lineWidth(0.03))
      fill(box(0.8, 0.73, 0.18, 0.19, radius: 0.04), UtterTheme.itemWhite, in: context)
      fill(oval(0.89, 0.75, 0.16, 0.05), UtterTheme.itemBrown, in: context)
    case .book:
      fill(box(0.78, 0.7, 0.26, 0.21, radius: 0.02), UtterTheme.itemBlue, in: context)
      line([(0.91, 0.72), (0.91, 0.89)], UtterTheme.itemWhite, width: 0.02, in: context)
    case .laptop:
      fill(box(0.77, 0.66, 0.25, 0.2, radius: 0.03), UtterTheme.itemGray, in: context)
      fill(box(0.8, 0.69, 0.19, 0.14, radius: 0.01), UtterTheme.itemBlue, in: context)
      fill(box(0.74, 0.86, 0.31, 0.05, radius: 0.02), UtterTheme.itemGray, in: context)
    case .balloon:
      var string = Path()
      string.move(to: scale.point(0.86, 0.88))
      string.addQuadCurve(to: scale.point(0.97, 0.46), control: scale.point(1.02, 0.7))
      context.stroke(string, with: .color(ink), style: scale.lineWidth(0.02))
      fill(oval(0.97, 0.35, 0.19, 0.23), UtterTheme.itemRed, in: context)
      fill(oval(0.94, 0.3, 0.04, 0.06), UtterTheme.itemWhite, width: 0, in: context)
    case .umbrella:
      line([(0.86, 0.92), (0.92, 0.44)], UtterTheme.itemBrown, width: 0.035, in: context)
      var canopy = Path()
      canopy.move(to: scale.point(0.75, 0.5))
      canopy.addCurve(
        to: scale.point(1.05, 0.54), control1: scale.point(0.78, 0.26),
        control2: scale.point(1.05, 0.3))
      canopy.addQuadCurve(to: scale.point(0.97, 0.53), control: scale.point(1.02, 0.49))
      canopy.addQuadCurve(to: scale.point(0.86, 0.515), control: scale.point(0.91, 0.47))
      canopy.addQuadCurve(to: scale.point(0.75, 0.5), control: scale.point(0.8, 0.46))
      canopy.closeSubpath()
      fill(canopy, UtterTheme.itemBlue, in: context)
    default: break
    }
  }

  private func drawFace(_ item: PetItem, in context: GraphicsContext) {
    let (y, offset) = eyes
    let xs = [0.5 - offset, 0.5 + offset]
    /// 左右をつなぐ線の端。レンズの内側の縁
    func bridge(_ half: Double, _ color: Color) {
      line([(xs[0] + half, y), (xs[1] - half, y)], color, width: 0.03, in: context)
    }
    switch item {
    case .roundGlasses:
      for x in xs {
        context.stroke(
          oval(x, y, 0.18, 0.18), with: .color(UtterTheme.itemBrown), style: scale.lineWidth(0.03))
      }
      bridge(0.09, UtterTheme.itemBrown)
    case .sunglasses:
      bridge(0.09, UtterTheme.itemDark)
      for x in xs {
        fill(box(x - 0.1, y - 0.06, 0.2, 0.14, radius: 0.05), UtterTheme.itemDark, in: context)
        line(
          [(x - 0.05, y - 0.02), (x - 0.01, y - 0.02)], UtterTheme.itemWhite, width: 0.02,
          in: context)
      }
    case .monocle:
      context.stroke(
        oval(xs[1], y, 0.2, 0.2), with: .color(UtterTheme.itemYellow), style: scale.lineWidth(0.035)
      )
      line(
        [(xs[1] + 0.09, y + 0.05), (xs[1] + 0.12, y + 0.24)], UtterTheme.itemYellow, width: 0.02,
        in: context)
    case .goggles:
      // ひもは、目にかからないようレンズの外側だけに描く
      for (outer, inner) in [(0.14, xs[0] - 0.11), (0.86, xs[1] + 0.11)] {
        line([(outer, y), (inner, y)], UtterTheme.itemDark, width: 0.05, in: context)
      }
      let lens = box(xs[0] - 0.11, y - 0.09, offset * 2 + 0.22, 0.18, radius: 0.08)
      context.fill(lens, with: .color(UtterTheme.itemBlue.opacity(0.35)))
      context.stroke(lens, with: .color(UtterTheme.itemOrange), style: scale.lineWidth(0.04))
    case .starGlasses:
      bridge(0.06, UtterTheme.itemPink)
      for x in xs {
        let lens = PetCanvasScale.star(center: scale.point(x, y), radius: scale.side * 0.13)
        context.fill(lens, with: .color(UtterTheme.itemYellow.opacity(0.4)))
        context.stroke(lens, with: .color(UtterTheme.itemPink), style: scale.lineWidth(0.03))
      }
    default: break
    }
  }

  private func drawHead(_ item: PetItem, in context: GraphicsContext) {
    /// 帽子のふちの高さ
    let base = headY + 0.05
    /// 丸い帽子の山
    func dome(_ half: Double, _ height: Double) -> Path {
      var path = Path()
      path.move(to: scale.point(0.5 - half, base))
      path.addCurve(
        to: scale.point(0.5 + half, base), control1: scale.point(0.5 - half, base - height * 1.3),
        control2: scale.point(0.5 + half, base - height * 1.3))
      path.closeSubpath()
      return path
    }
    switch item {
    case .strawHat:
      fill(oval(0.5, base, 0.72, 0.13), UtterTheme.itemStraw, in: context)
      fill(dome(0.2, 0.22), UtterTheme.itemStraw, in: context)
      line(
        [(0.32, base - 0.04), (0.68, base - 0.04)], UtterTheme.itemRed, width: 0.05, in: context)
    case .headphones:
      let y = eyes.y
      var band = Path()
      band.move(to: scale.point(0.1, y))
      band.addCurve(
        to: scale.point(0.9, y), control1: scale.point(0.1, headY - 0.18),
        control2: scale.point(0.9, headY - 0.18))
      context.stroke(band, with: .color(ink), style: scale.lineWidth(0.08))
      context.stroke(band, with: .color(UtterTheme.itemGray), style: scale.lineWidth(0.04))
      for x in [0.09, 0.91] {
        fill(box(x - 0.06, y - 0.1, 0.12, 0.2, radius: 0.05), UtterTheme.itemBlue, in: context)
      }
    case .beret:
      line([(0.52, base - 0.13), (0.55, base - 0.2)], ink, width: 0.03, in: context)
      fill(oval(0.52, base - 0.05, 0.56, 0.18), UtterTheme.itemPurple, in: context)
    case .knitHat:
      fill(dome(0.24, 0.22), UtterTheme.itemRed, in: context)
      fill(oval(0.5, base - 0.23, 0.13, 0.13), UtterTheme.itemWhite, in: context)
      fill(box(0.23, base - 0.05, 0.54, 0.09, radius: 0.04), UtterTheme.itemWhite, in: context)
    case .wizardHat:
      fill(oval(0.5, base, 0.64, 0.12), UtterTheme.itemPurple, in: context)
      fill(
        polygon((0.32, base), (0.68, base), (0.58, base - 0.32)), UtterTheme.itemPurple, in: context
      )
      line(
        [(0.34, base - 0.03), (0.66, base - 0.03)], UtterTheme.itemYellow, width: 0.04, in: context)
    case .crown:
      let top = base - 0.2
      fill(
        polygon(
          (0.32, base), (0.28, top), (0.41, base - 0.1), (0.5, top - 0.03), (0.59, base - 0.1),
          (0.72, top), (0.68, base)), UtterTheme.itemYellow, in: context)
      fill(oval(0.5, base - 0.05, 0.06, 0.06), UtterTheme.itemRed, in: context)
    case .santaHat:
      var hat = Path()
      hat.move(to: scale.point(0.27, base))
      hat.addQuadCurve(to: scale.point(0.78, base - 0.14), control: scale.point(0.42, base - 0.4))
      hat.addQuadCurve(to: scale.point(0.71, base), control: scale.point(0.68, base - 0.12))
      hat.closeSubpath()
      fill(hat, UtterTheme.itemRed, in: context)
      fill(oval(0.79, base - 0.11, 0.12, 0.12), UtterTheme.itemWhite, in: context)
      fill(box(0.23, base - 0.05, 0.54, 0.09, radius: 0.04), UtterTheme.itemWhite, in: context)
    default: break
    }
  }

  // MARK: - 図形

  func oval(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Path {
    scale.ellipse(center: x, y, width: width, height: height)
  }

  func box(
    _ x: Double, _ y: Double, _ width: Double, _ height: Double, radius: Double
  ) -> Path {
    Path(roundedRect: scale.rect(x, y, width, height), cornerRadius: radius * scale.side)
  }

  func polygon(_ points: (Double, Double)...) -> Path {
    var path = Path()
    path.addLines(points.map { scale.point($0.0, $0.1) })
    path.closeSubpath()
    return path
  }

  func line(
    _ points: [(Double, Double)], _ color: Color, width: Double, in context: GraphicsContext
  ) {
    var path = Path()
    path.addLines(points.map { scale.point($0.0, $0.1) })
    context.stroke(path, with: .color(color), style: scale.lineWidth(width))
  }

  func fill(
    _ path: Path, _ color: Color, width: Double = 0.025, in context: GraphicsContext
  ) {
    context.fill(path, with: .color(color))
    if width > 0 { context.stroke(path, with: .color(ink), style: scale.lineWidth(width)) }
  }
}

#Preview("着せ替え") {
  LazyVGrid(columns: Array(repeating: GridItem(), count: 6)) {
    ForEach(PetItem.allCases, id: \.self) { item in
      PetView(kind: .cat, mood: .idle, look: PetLook(stage: .growing, outfit: [item]))
    }
  }
  .padding(32)
}
