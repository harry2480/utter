import SwiftUI
import UtterCore

/// 体の色・服・オーラの絵（PET-08）。どの種類にも同じ絵を使うため、体の色は描いた絵を染め、服は体の形で切り抜く
extension PetOutfitPainter {
  /// 体の色。付けていなければ `nil`（生まれたままの色）
  static func tint(_ outfit: Set<PetItem>) -> Color? {
    switch outfit.first(where: { $0.slot == .color }) {
    case .pastelColor: UtterTheme.petTintPastel
    case .mintColor: UtterTheme.petTintMint
    case .nightColor: UtterTheme.petTintNight
    case .goldColor: UtterTheme.petTintGold
    default: nil
    }
  }

  /// 体の色を付けて描く。元の色を薄めて明るくしてから染める。線と目も少し薄くなるが、見分けられる濃さで残る
  static func drawTinted(
    _ tint: Color?, in context: GraphicsContext, _ draw: (inout GraphicsContext) -> Void
  ) {
    var context = context
    if let tint {
      context.addFilter(.colorMultiply(tint))
      context.addFilter(.brightness(0.18))
      context.addFilter(.grayscale(0.85))
    }
    draw(&context)
  }

  /// 服。`drawBody` は体の絵で、服をその形で切り抜くのに使う
  func drawClothes(
    _ outfit: Set<PetItem>, in context: GraphicsContext,
    drawBody: (inout GraphicsContext) -> Void
  ) {
    guard let item = outfit.first(where: { $0.slot == .clothes }) else { return }
    var context = context
    context.clipToLayer { mask in
      // 体の縁の線が服に隠れないよう、少し縮めた形で切り抜く
      mask.translateBy(x: scale.side * 0.035, y: scale.side * 0.045)
      mask.scaleBy(x: 0.93, y: 0.93)
      drawBody(&mask)
    }
    if let torso { context.clip(to: torso) }
    // ことだまは吹き出しの形で下が細いため、服を上げて着せる。話しかけの点は服の下に隠れる
    if kind == .kotodama { context.translateBy(x: 0, y: scale.side * -0.09) }
    switch item {
    case .hoodie:
      cloth(UtterTheme.itemBlue, in: context)
      for x in [0.45, 0.55] {
        line([(x, 0.8), (x, 0.87)], UtterTheme.itemWhite, width: 0.02, in: context)
      }
      line([(0.4, 0.96), (0.43, 0.9), (0.57, 0.9), (0.6, 0.96)], ink, width: 0.015, in: context)
    case .suit:
      cloth(UtterTheme.itemDark, in: context)
      fill(
        polygon((0.41, 0.785), (0.59, 0.785), (0.5, 0.94)), UtterTheme.itemWhite, width: 0.01,
        in: context)
      fill(
        polygon((0.47, 0.79), (0.53, 0.79), (0.52, 0.89), (0.5, 0.92), (0.48, 0.89)),
        UtterTheme.itemRed, width: 0, in: context)
    case .sweater:
      cloth(UtterTheme.itemGreen, in: context)
      let xs = Array(stride(from: 0.05, through: 0.95, by: 0.05))
      line(
        xs.enumerated().map { ($1, $0.isMultiple(of: 2) ? 0.85 : 0.89) }, UtterTheme.itemWhite,
        width: 0.025, in: context)
    case .raincoat:
      cloth(UtterTheme.itemYellow, in: context)
      line([(0.5, 0.79), (0.5, 1)], ink, width: 0.015, in: context)
      for y in [0.85, 0.91] {
        fill(oval(0.54, y, 0.03, 0.03), UtterTheme.itemWhite, width: 0.01, in: context)
      }
    case .workVest:
      cloth(UtterTheme.itemOrange, in: context)
      for x in [0.38, 0.62] {
        line([(x, 0.81), (x, 1)], UtterTheme.itemYellow, width: 0.045, in: context)
      }
      line([(0, 0.9), (1, 0.9)], UtterTheme.itemWhite, width: 0.03, in: context)
    case .kimono:
      cloth(UtterTheme.itemRed, in: context)
      line([(0.6, 0.77), (0.44, 0.9)], UtterTheme.itemWhite, width: 0.035, in: context)
      line([(0.4, 0.77), (0.56, 0.9)], UtterTheme.itemWhite, width: 0.035, in: context)
      fill(box(-0.05, 0.89, 1.1, 0.07, radius: 0), UtterTheme.itemYellow, width: 0.015, in: context)
    default: break
    }
  }

  /// 足や腕のある種類の、胴の範囲。足や腕まで服の色にしないために使う。各種類の体の形と合わせる
  private var torso: Path? {
    switch kind {
    case .chick: oval(0.5, 0.58, 0.69, 0.63)
    case .penguin: oval(0.5, 0.54, 0.66, 0.77)
    case .owl: oval(0.5, 0.6, 0.66, 0.63)
    case .robot, .starRobot, .monitorRobot, .pinkRobot:
      box(0.325, 0.68, 0.35, 0.255, radius: 0.065)
    case .cat, .dog, .slime, .rabbit, .fox, .dragon, .kotodama, .jelly, .ghost: nil
    }
  }

  /// 首もとから下の生地。体の形に切り抜かれるため、左右と下は広めに塗る
  private func cloth(_ color: Color, in context: GraphicsContext) {
    var path = Path()
    path.move(to: scale.point(-0.05, 0.74))
    path.addQuadCurve(to: scale.point(1.05, 0.74), control: scale.point(0.5, 0.84))
    path.addLine(to: scale.point(1.05, 1.1))
    path.addLine(to: scale.point(-0.05, 1.1))
    path.closeSubpath()
    fill(path, color, width: 0.02, in: context)
  }

  /// 体のまわりのオーラ。ほかのどれよりも後ろに描く
  func drawAura(_ outfit: Set<PetItem>, in context: GraphicsContext) {
    switch outfit.first(where: { $0.slot == .aura }) {
    case .lightAura:
      let gradient = Gradient(colors: [
        UtterTheme.itemYellow, UtterTheme.itemYellow.opacity(0.5), UtterTheme.itemYellow.opacity(0),
      ])
      context.fill(
        oval(0.5, 0.5, 1.14, 1.14),
        with: .radialGradient(
          gradient, center: scale.point(0.5, 0.5), startRadius: scale.side * 0.3,
          endRadius: scale.side * 0.57))
    case .starAura:
      for (x, y, size) in [
        (0.04, 0.2, 0.09), (0.96, 0.14, 0.09), (0.2, 0.0, 0.06), (0.82, -0.02, 0.05),
        (0.0, 0.62, 0.055), (0.99, 0.56, 0.065),
      ] {
        fill(star(x, y, size), UtterTheme.itemYellow, width: 0.015, in: context)
      }
    case .noteAura:
      for (x, y) in [(0.0, 0.24), (0.93, 0.18), (-0.02, 0.66), (0.95, 0.62)] {
        line(
          [(x + 0.04, y), (x + 0.04, y - 0.14), (x + 0.09, y - 0.1)], UtterTheme.itemPurple,
          width: 0.025, in: context)
        fill(oval(x, y, 0.09, 0.07), UtterTheme.itemPurple, width: 0, in: context)
      }
    case .fireAura:
      for (inset, color) in [(0.0, UtterTheme.itemOrange), (0.07, UtterTheme.itemYellow)] {
        fill(flame(inset), color, width: 0, in: context)
      }
    case .rainbowAura:
      let colors = [
        UtterTheme.itemRed, UtterTheme.itemYellow, UtterTheme.itemGreen, UtterTheme.itemBlue,
      ]
      for (index, color) in colors.enumerated() {
        var arc = Path()
        arc.addArc(
          center: scale.point(0.5, 0.52), radius: scale.side * (0.535 - Double(index) * 0.05),
          startAngle: .degrees(160), endAngle: .degrees(380), clockwise: false)
        context.stroke(arc, with: .color(color), style: scale.lineWidth(0.05))
      }
    case .heartAura:
      for (x, y, size) in Self.scattered {
        fill(heart(x, y, size), UtterTheme.itemPink, width: 0.015, in: context)
      }
    case .petalAura:
      for (x, y, size) in Self.scattered {
        for index in 0..<5 {
          let angle = Double(index) * .pi * 2 / 5 - .pi / 2
          fill(
            oval(x + cos(angle) * size * 0.55, y + sin(angle) * size * 0.55, size, size),
            UtterTheme.itemPink, width: 0.008, in: context)
        }
        fill(oval(x, y, size * 0.6, size * 0.6), UtterTheme.itemWhite, width: 0, in: context)
      }
    case .moonAura:
      fill(oval(0.5, 0.48, 1.1, 1.1), UtterTheme.itemYellow, in: context)
      for (x, y, size) in [(0.12, 0.3, 0.12), (0.9, 0.36, 0.09), (0.8, 0.14, 0.07)] {
        fill(oval(x, y, size, size), UtterTheme.itemStraw, width: 0, in: context)
      }
    case .snowAura:
      for (x, y, size) in Self.scattered {
        for index in 0..<3 {
          let angle = Double(index) * .pi / 3 + .pi / 2
          let (dx, dy) = (cos(angle) * size * 0.85, sin(angle) * size * 0.85)
          let points = [(x - dx, y - dy), (x + dx, y + dy)]
          line(points, UtterTheme.itemBlue, width: 0.035, in: context)
          line(points, UtterTheme.itemWhite, width: 0.018, in: context)
        }
      }
    default: break
    }
  }

  /// 体のまわりに散らす場所と大きさ
  private static let scattered = [
    (0.04, 0.2, 0.08), (0.96, 0.14, 0.08), (0.2, 0.01, 0.06), (0.82, -0.01, 0.055),
    (0.0, 0.62, 0.06), (0.99, 0.56, 0.07),
  ]

  private func heart(_ x: Double, _ y: Double, _ size: Double) -> Path {
    var path = Path()
    path.move(to: scale.point(x, y + size))
    path.addCurve(
      to: scale.point(x, y - size * 0.4), control1: scale.point(x - size * 2, y - size * 0.3),
      control2: scale.point(x - size * 0.7, y - size * 1.5))
    path.addCurve(
      to: scale.point(x, y + size), control1: scale.point(x + size * 0.7, y - size * 1.5),
      control2: scale.point(x + size * 2, y - size * 0.3))
    path.closeSubpath()
    return path
  }

  private func star(_ x: Double, _ y: Double, _ radius: Double) -> Path {
    PetCanvasScale.star(center: scale.point(x, y), radius: radius * scale.side)
  }

  /// 体を包む炎。`inset` の分だけ内側に描く
  private func flame(_ inset: Double) -> Path {
    var path = Path()
    path.move(to: scale.point(0.5, 1.02 - inset))
    path.addQuadCurve(to: scale.point(-0.05 + inset, 0.42), control: scale.point(-0.07 + inset, 1))
    for (tipX, tipY, valleyX, valleyY) in [
      (0.03, 0.12, 0.15, 0.24), (0.27, -0.06, 0.4, 0.12), (0.56, -0.09, 0.64, 0.12),
      (0.8, -0.04, 0.86, 0.24), (0.97, 0.1, 1.05 - inset, 0.42),
    ] {
      path.addLine(to: scale.point(tipX, tipY + inset * 1.6))
      path.addLine(to: scale.point(valleyX, valleyY + inset))
    }
    path.addQuadCurve(to: scale.point(0.5, 1.02 - inset), control: scale.point(1.07 - inset, 1))
    path.closeSubpath()
    return path
  }
}

#Preview("体の色・服・オーラ") {
  LazyVGrid(columns: Array(repeating: GridItem(), count: 5)) {
    ForEach(PetItem.allCases.filter { [.color, .clothes, .aura].contains($0.slot) }, id: \.self) {
      PetView(kind: .cat, mood: .idle, look: PetLook(stage: .growing, outfit: [$0]))
    }
  }
  .padding(32)
}
