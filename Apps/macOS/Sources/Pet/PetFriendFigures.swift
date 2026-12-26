import SwiftUI

// 組み込みのペットのうち、ぷるスライム・おばけ・ロボの仲間（PET-02, PET-07）。描き方の約束は `PetFigures.swift` と同じ。

/// ぷるスライム。平たく広がったゼリーのようなスライム
struct JellyFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.jellyInk

    var body = Path()
    body.move(to: scale.point(0.12, 0.9))
    body.addCurve(
      to: scale.point(0.5, 0.24), control1: scale.point(0.02, 0.58),
      control2: scale.point(0.2, 0.24))
    body.addCurve(
      to: scale.point(0.88, 0.9), control1: scale.point(0.8, 0.24),
      control2: scale.point(0.98, 0.58))
    body.addQuadCurve(to: scale.point(0.12, 0.9), control: scale.point(0.5, 0.98))
    body.closeSubpath()
    scale.draw(body, fill: UtterTheme.jellyBody, ink: ink, in: context)

    // 光と、中の泡
    var shine = Path()
    shine.move(to: scale.point(0.22, 0.5))
    shine.addQuadCurve(to: scale.point(0.38, 0.34), control: scale.point(0.26, 0.38))
    context.stroke(shine, with: .color(UtterTheme.jellyShine), style: scale.lineWidth(0.05))
    for (x, y, size) in [(0.75, 0.8, 0.07), (0.82, 0.7, 0.045), (0.26, 0.82, 0.05)] {
      context.fill(
        scale.ellipse(center: x, y, width: size, height: size),
        with: .color(UtterTheme.jellyShine.opacity(0.7)))
    }

    PetFace(eyeY: 0.58, eyeOffset: 0.14, mouthY: 0.7, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// おばけ。裾が波打つ白いおばけ
struct GhostFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.ghostInk

    // 手
    for direction in [-1.0, 1.0] {
      scale.draw(
        scale.ellipse(center: 0.5 + direction * 0.36, 0.62, width: 0.16, height: 0.12),
        fill: UtterTheme.ghostBody, ink: ink, in: context)
    }

    var body = Path()
    body.move(to: scale.point(0.18, 0.9))
    body.addLine(to: scale.point(0.18, 0.46))
    body.addCurve(
      to: scale.point(0.82, 0.46), control1: scale.point(0.18, 0.02),
      control2: scale.point(0.82, 0.02))
    body.addLine(to: scale.point(0.82, 0.9))
    for x in [0.66, 0.5, 0.34, 0.18] {
      // 裾の山を、右から左へ4つ
      body.addQuadCurve(to: scale.point(x, 0.88), control: scale.point(x + 0.08, 1.0))
      if x > 0.2 { body.addLine(to: scale.point(x, 0.86)) }
    }
    body.closeSubpath()
    scale.draw(body, fill: UtterTheme.ghostBody, ink: ink, in: context)

    PetFace(eyeY: 0.45, eyeOffset: 0.12, mouthY: 0.57, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// ロボの仲間。体の形は同じで、色・頭の飾り・胸のしるし・顔の画面が違う
struct RobotFigure: PetFigure {
  /// 頭と胸に付けるもの
  enum Emblem: Sendable {
    case circle
    case star
    case heart
    /// 2本のアンテナ（胸には点滅するランプの列）
    case antennas
  }

  let shell: Color
  let screen: Color
  let accent: Color
  /// 画面に映す目と口の色
  var faceInk = UtterTheme.petInk
  let emblem: Emblem

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.petInk

    drawAntenna(in: context, scale: scale, ink: ink)

    // 腕
    var arms = Path()
    for direction in [-1.0, 1.0] {
      arms.move(to: scale.point(0.5 + direction * 0.2, 0.78))
      arms.addLine(to: scale.point(0.5 + direction * 0.3, 0.86))
    }
    context.stroke(arms, with: .color(ink), style: scale.lineWidth(0.1))
    context.stroke(arms, with: .color(accent), style: scale.lineWidth(0.05))

    // 体と胸のしるし
    scale.draw(
      roundedRect(0.31, 0.68, 0.38, 0.27, radius: 0.08, scale), fill: shell, ink: ink, in: context)
    drawChestMark(in: context, scale: scale)

    // 耳のねじ・頭・顔の画面
    for x in [0.14, 0.86] {
      scale.draw(
        roundedRect(x - 0.05, 0.4, 0.1, 0.16, radius: 0.04, scale), fill: accent, ink: ink,
        in: context)
    }
    scale.draw(
      roundedRect(0.16, 0.22, 0.68, 0.5, radius: 0.14, scale), fill: shell, ink: ink, in: context)
    scale.draw(
      roundedRect(0.23, 0.33, 0.54, 0.33, radius: 0.09, scale), fill: screen, ink: ink, width: 0.02,
      in: context)

    PetFace(eyeY: 0.46, eyeOffset: 0.13, mouthY: 0.56, ink: faceInk)
      .draw(expression, in: &context, side: side)
  }

  /// 胸のしるし。最終進化では首巻きの上に、留め具の代わりとして描き直す
  func drawChestMark(in context: GraphicsContext, scale: PetCanvasScale) {
    if emblem == .antennas {
      for x in [0.42, 0.5, 0.58] {
        context.fill(
          scale.ellipse(center: x, 0.84, width: 0.05, height: 0.05), with: .color(accent))
      }
    } else {
      scale.draw(
        emblemPath(center: 0.5, 0.84, radius: 0.055, scale), fill: accent, ink: UtterTheme.petInk,
        width: 0.015,
        in: context)
    }
  }

  private func drawAntenna(in context: GraphicsContext, scale: PetCanvasScale, ink: Color) {
    if emblem == .antennas {
      for direction in [-1.0, 1.0] {
        var stem = Path()
        stem.move(to: scale.point(0.5 + direction * 0.08, 0.24))
        stem.addLine(to: scale.point(0.5 + direction * 0.2, 0.11))
        context.stroke(stem, with: .color(ink), style: scale.lineWidth(0.03))
        scale.draw(
          scale.ellipse(center: 0.5 + direction * 0.2, 0.11, width: 0.07, height: 0.07),
          fill: accent, ink: ink, width: 0.02, in: context)
      }
      return
    }
    var stem = Path()
    stem.move(to: scale.point(0.5, 0.24))
    stem.addLine(to: scale.point(0.5, 0.14))
    context.stroke(stem, with: .color(ink), style: scale.lineWidth(0.03))
    scale.draw(
      emblemPath(center: 0.5, 0.115, radius: 0.065, scale), fill: accent, ink: ink, width: 0.02,
      in: context)
  }

  private func emblemPath(
    center x: Double, _ y: Double, radius: Double, _ scale: PetCanvasScale
  ) -> Path {
    var path = Path()
    switch emblem {
    case .circle, .antennas:
      path = scale.ellipse(center: x, y, width: radius * 1.6, height: radius * 1.6)
    case .star:
      for index in 0..<10 {
        let angle = -Double.pi / 2 + Double(index) * .pi / 5
        let length = index.isMultiple(of: 2) ? radius : radius * 0.5
        let point = scale.point(x + length * cos(angle), y + length * sin(angle))
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
      }
      path.closeSubpath()
    case .heart:
      let bottom = scale.point(x, y + radius)
      path.move(to: bottom)
      path.addCurve(
        to: scale.point(x, y - radius * 0.4),
        control1: scale.point(x - radius * 2, y - radius * 0.2),
        control2: scale.point(x - radius, y - radius * 1.5))
      path.addCurve(
        to: bottom, control1: scale.point(x + radius, y - radius * 1.5),
        control2: scale.point(x + radius * 2, y - radius * 0.2))
      path.closeSubpath()
    }
    return path
  }

  private func roundedRect(
    _ x: Double, _ y: Double, _ width: Double, _ height: Double, radius: Double,
    _ scale: PetCanvasScale
  ) -> Path {
    Path(roundedRect: scale.rect(x, y, width, height), cornerRadius: radius * scale.side)
  }
}

extension RobotFigure {
  /// ロボ
  static let standard = RobotFigure(
    shell: UtterTheme.robotShell, screen: UtterTheme.robotScreen, accent: UtterTheme.robotAccent,
    emblem: .circle)
  /// ほしロボ
  static let star = RobotFigure(
    shell: UtterTheme.starRobotShell, screen: UtterTheme.robotScreen,
    accent: UtterTheme.starRobotAccent, emblem: .star)
  /// モニターロボ。暗い画面に明るい目と口を映す
  static let monitor = RobotFigure(
    shell: UtterTheme.monitorRobotShell, screen: UtterTheme.monitorRobotScreen,
    accent: UtterTheme.monitorRobotAccent, faceInk: UtterTheme.monitorRobotFace,
    emblem: .antennas)
  /// ももいろロボ
  static let pink = RobotFigure(
    shell: UtterTheme.pinkRobotShell, screen: UtterTheme.robotScreen,
    accent: UtterTheme.pinkRobotAccent, emblem: .heart)
}
