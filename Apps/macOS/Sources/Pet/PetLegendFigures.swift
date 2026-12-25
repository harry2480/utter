import SwiftUI

// 組み込みのペットのうち、ちびりゅう・ふくろう・ことだま（PET-02, PET-07）。描き方の約束は `PetFigures.swift` と同じ。

/// ちびりゅう。角とひれのある緑の竜
struct DragonFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.petInk
    let skin = UtterTheme.dragonSkin

    scale.draw(
      scale.ellipse(center: 0.5, 0.83, width: 0.56, height: 0.3), fill: skin, ink: ink, in: context)
    context.fill(
      scale.ellipse(center: 0.5, 0.87, width: 0.3, height: 0.18),
      with: .color(UtterTheme.dragonBelly))

    for direction in [-1.0, 1.0] {
      var horn = Path()
      horn.move(to: scale.point(0.5 + direction * 0.14, 0.26))
      horn.addLine(to: scale.point(0.5 + direction * 0.24, 0.07))
      horn.addLine(to: scale.point(0.5 + direction * 0.29, 0.3))
      horn.closeSubpath()
      scale.draw(horn, fill: UtterTheme.dragonHorn, ink: ink, width: 0.025, in: context)

      var fin = Path()
      fin.move(to: scale.point(0.5 + direction * 0.32, 0.38))
      fin.addLine(to: scale.point(0.5 + direction * 0.46, 0.33))
      fin.addLine(to: scale.point(0.5 + direction * 0.43, 0.54))
      fin.closeSubpath()
      scale.draw(fin, fill: skin, ink: ink, width: 0.025, in: context)
    }

    scale.draw(
      scale.ellipse(center: 0.5, 0.47, width: 0.72, height: 0.56), fill: skin, ink: ink, in: context
    )

    // 口のまわりと鼻の穴
    context.fill(
      scale.ellipse(center: 0.5, 0.6, width: 0.36, height: 0.2),
      with: .color(UtterTheme.dragonBelly))
    for x in [0.46, 0.54] {
      context.fill(
        scale.ellipse(center: x, 0.545, width: 0.028, height: 0.024), with: .color(ink))
    }

    PetFace(eyeY: 0.43, eyeOffset: 0.14, mouthY: 0.6, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// ふくろう。目のまわりが丸く明るい。口の代わりにくちばしを開け閉めする
struct OwlFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.petInk

    // 足
    var feet = Path()
    for direction in [-1.0, 1.0] {
      feet.move(to: scale.point(0.5 + direction * 0.07, 0.95))
      feet.addLine(to: scale.point(0.5 + direction * 0.15, 0.95))
    }
    context.stroke(feet, with: .color(UtterTheme.petBeak), style: scale.lineWidth(0.04))

    // 体（上の角が羽角になる）
    var body = Path()
    body.move(to: scale.point(0.18, 0.26))
    body.addLine(to: scale.point(0.22, 0.08))
    body.addLine(to: scale.point(0.38, 0.16))
    body.addQuadCurve(to: scale.point(0.62, 0.16), control: scale.point(0.5, 0.12))
    body.addLine(to: scale.point(0.78, 0.08))
    body.addLine(to: scale.point(0.82, 0.26))
    body.addQuadCurve(to: scale.point(0.76, 0.82), control: scale.point(0.9, 0.6))
    body.addQuadCurve(to: scale.point(0.24, 0.82), control: scale.point(0.5, 1.04))
    body.addQuadCurve(to: scale.point(0.18, 0.26), control: scale.point(0.1, 0.6))
    body.closeSubpath()
    scale.draw(body, fill: UtterTheme.owlFeather, ink: ink, in: context)

    for direction in [-1.0, 1.0] {
      scale.draw(
        scale.ellipse(center: 0.5 + direction * 0.14, 0.42, width: 0.28, height: 0.28),
        fill: UtterTheme.owlFace, ink: ink, width: 0.02, in: context)

      var wing = Path()
      wing.move(to: scale.point(0.5 + direction * 0.3, 0.54))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.22, 0.86),
        control: scale.point(0.5 + direction * 0.36, 0.74))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.3, 0.54),
        control: scale.point(0.5 + direction * 0.2, 0.66))
      wing.closeSubpath()
      scale.draw(wing, fill: UtterTheme.owlWing, ink: ink, width: 0.02, in: context)
    }

    // 胸の羽の模様
    var feathers = Path()
    for y in [0.72, 0.8] {
      feathers.move(to: scale.point(0.42, y))
      feathers.addQuadCurve(to: scale.point(0.5, y), control: scale.point(0.46, y + 0.05))
      feathers.addQuadCurve(to: scale.point(0.58, y), control: scale.point(0.54, y + 0.05))
    }
    context.stroke(feathers, with: .color(ink.opacity(0.5)), style: scale.lineWidth(0.02))

    PetFace(eyeY: 0.42, eyeOffset: 0.14, mouthY: 0.58, ink: ink, drawsMouth: false)
      .draw(expression, in: &context, side: side)
    PetBeak(y: 0.5, color: UtterTheme.petBeak, ink: ink)
      .draw(expression.mouth, in: context, scale: scale)
  }
}

/// ことだま。話した言葉の吹き出しの形をした精霊
struct KotodamaFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.kotodamaInk

    var body = Path()
    body.move(to: scale.point(0.5, 0.14))
    body.addQuadCurve(to: scale.point(0.88, 0.48), control: scale.point(0.88, 0.14))
    body.addQuadCurve(to: scale.point(0.56, 0.8), control: scale.point(0.88, 0.79))
    body.addLine(to: scale.point(0.46, 0.96))
    body.addLine(to: scale.point(0.42, 0.8))
    body.addQuadCurve(to: scale.point(0.12, 0.48), control: scale.point(0.12, 0.78))
    body.addQuadCurve(to: scale.point(0.5, 0.14), control: scale.point(0.12, 0.14))
    body.closeSubpath()
    scale.draw(body, fill: UtterTheme.kotodamaBody, ink: ink, in: context)

    // 光と、話しかけの点
    var shine = Path()
    shine.move(to: scale.point(0.23, 0.36))
    shine.addQuadCurve(to: scale.point(0.42, 0.23), control: scale.point(0.28, 0.25))
    context.stroke(
      shine, with: .color(UtterTheme.kotodamaShine), style: scale.lineWidth(0.045))
    for x in [0.41, 0.5, 0.59] {
      context.fill(
        scale.ellipse(center: x, 0.72, width: 0.05, height: 0.05), with: .color(UtterTheme.petMark))
    }

    PetFace(eyeY: 0.47, eyeOffset: 0.13, mouthY: 0.59, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}
