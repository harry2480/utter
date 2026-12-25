import SwiftUI

// 組み込みのペットのうち、うさぎ・きつね・ペンギン（PET-02, PET-07）。描き方の約束は `PetFigures.swift` と同じ。

/// うさぎ。長い耳の白いうさぎ
struct RabbitFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.petInk
    let fur = UtterTheme.rabbitFur

    scale.draw(
      scale.ellipse(center: 0.5, 0.85, width: 0.54, height: 0.26), fill: fur, ink: ink, in: context)

    // 耳（外側と内側）。枠の上に届かないよう、頭を低めに置いて長さを取る
    for direction in [-1.0, 1.0] {
      var ear = Path()
      ear.move(to: scale.point(0.5 + direction * 0.06, 0.38))
      ear.addQuadCurve(
        to: scale.point(0.5 + direction * 0.19, 0.06),
        control: scale.point(0.5 + direction * 0.05, 0.06))
      ear.addQuadCurve(
        to: scale.point(0.5 + direction * 0.25, 0.4),
        control: scale.point(0.5 + direction * 0.33, 0.12))
      ear.closeSubpath()
      scale.draw(ear, fill: fur, ink: ink, in: context)

      var inner = Path()
      inner.move(to: scale.point(0.5 + direction * 0.12, 0.35))
      inner.addQuadCurve(
        to: scale.point(0.5 + direction * 0.185, 0.12),
        control: scale.point(0.5 + direction * 0.11, 0.13))
      inner.addQuadCurve(
        to: scale.point(0.5 + direction * 0.2, 0.36),
        control: scale.point(0.5 + direction * 0.26, 0.17))
      inner.closeSubpath()
      context.fill(inner, with: .color(UtterTheme.rabbitInnerEar))
    }

    scale.draw(
      scale.ellipse(center: 0.5, 0.55, width: 0.7, height: 0.5), fill: fur, ink: ink, in: context)

    var nose = Path()
    nose.move(to: scale.point(0.47, 0.605))
    nose.addLine(to: scale.point(0.53, 0.605))
    nose.addLine(to: scale.point(0.5, 0.64))
    nose.closeSubpath()
    context.fill(nose, with: .color(UtterTheme.petNose))

    PetFace(eyeY: 0.53, eyeOffset: 0.13, mouthY: 0.65, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// きつね。とがった耳と白い頬
struct FoxFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.petInk
    let fur = UtterTheme.foxFur

    scale.draw(
      scale.ellipse(center: 0.5, 0.83, width: 0.54, height: 0.3), fill: fur, ink: ink, in: context)
    context.fill(
      scale.ellipse(center: 0.5, 0.87, width: 0.28, height: 0.18), with: .color(UtterTheme.foxWhite)
    )

    // 耳（外側と内側）
    for direction in [-1.0, 1.0] {
      var ear = Path()
      ear.move(to: scale.point(0.5 + direction * 0.36, 0.42))
      ear.addLine(to: scale.point(0.5 + direction * 0.33, 0.07))
      ear.addLine(to: scale.point(0.5 + direction * 0.08, 0.24))
      ear.closeSubpath()
      scale.draw(ear, fill: fur, ink: ink, in: context)

      var inner = Path()
      inner.move(to: scale.point(0.5 + direction * 0.3, 0.3))
      inner.addLine(to: scale.point(0.5 + direction * 0.3, 0.15))
      inner.addLine(to: scale.point(0.5 + direction * 0.17, 0.24))
      inner.closeSubpath()
      context.fill(inner, with: .color(UtterTheme.foxInnerEar))
    }

    // 頭（あごへ細くなる）
    var head = Path()
    head.move(to: scale.point(0.12, 0.44))
    head.addQuadCurve(to: scale.point(0.5, 0.18), control: scale.point(0.16, 0.18))
    head.addQuadCurve(to: scale.point(0.88, 0.44), control: scale.point(0.84, 0.18))
    head.addQuadCurve(to: scale.point(0.5, 0.74), control: scale.point(0.78, 0.74))
    head.addQuadCurve(to: scale.point(0.12, 0.44), control: scale.point(0.22, 0.74))
    head.closeSubpath()
    context.fill(head, with: .color(fur))
    for direction in [-1.0, 1.0] {
      var cheek = Path()
      cheek.move(to: scale.point(0.5 + direction * 0.36, 0.46))
      cheek.addQuadCurve(
        to: scale.point(0.5, 0.73), control: scale.point(0.5 + direction * 0.28, 0.73))
      cheek.addQuadCurve(
        to: scale.point(0.5 + direction * 0.36, 0.46),
        control: scale.point(0.5 + direction * 0.06, 0.53))
      cheek.closeSubpath()
      context.fill(cheek, with: .color(UtterTheme.foxWhite))
    }
    context.stroke(head, with: .color(ink), style: scale.lineWidth(0.03))

    context.fill(
      scale.ellipse(center: 0.5, 0.55, width: 0.08, height: 0.06), with: .color(ink))

    PetFace(eyeY: 0.45, eyeOffset: 0.14, mouthY: 0.61, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// ペンギン。口の代わりにくちばしを開け閉めする
struct PenguinFigure: PetFigure {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let ink = UtterTheme.penguinInk
    let feather = UtterTheme.penguinBody

    // 足
    var feet = Path()
    for direction in [-1.0, 1.0] {
      feet.move(to: scale.point(0.5 + direction * 0.12, 0.94))
      feet.addLine(to: scale.point(0.5 + direction * 0.22, 0.94))
    }
    context.stroke(feet, with: .color(UtterTheme.petBeak), style: scale.lineWidth(0.06))

    // 翼
    for direction in [-1.0, 1.0] {
      var wing = Path()
      wing.move(to: scale.point(0.5 + direction * 0.28, 0.5))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.34, 0.82),
        control: scale.point(0.5 + direction * 0.46, 0.66))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.28, 0.5),
        control: scale.point(0.5 + direction * 0.26, 0.7))
      wing.closeSubpath()
      scale.draw(wing, fill: feather, ink: ink, in: context)
    }

    // 体と、顔からおなかへ続く白い所
    var body = Path()
    body.move(to: scale.point(0.5, 0.12))
    body.addQuadCurve(to: scale.point(0.82, 0.54), control: scale.point(0.82, 0.12))
    body.addQuadCurve(to: scale.point(0.5, 0.94), control: scale.point(0.84, 0.94))
    body.addQuadCurve(to: scale.point(0.18, 0.54), control: scale.point(0.16, 0.94))
    body.addQuadCurve(to: scale.point(0.5, 0.12), control: scale.point(0.18, 0.12))
    body.closeSubpath()
    scale.draw(body, fill: feather, ink: ink, in: context)

    var belly = Path()
    belly.move(to: scale.point(0.5, 0.36))
    belly.addQuadCurve(to: scale.point(0.69, 0.33), control: scale.point(0.59, 0.25))
    belly.addQuadCurve(to: scale.point(0.7, 0.54), control: scale.point(0.77, 0.42))
    belly.addQuadCurve(to: scale.point(0.5, 0.88), control: scale.point(0.74, 0.88))
    belly.addQuadCurve(to: scale.point(0.3, 0.54), control: scale.point(0.26, 0.88))
    belly.addQuadCurve(to: scale.point(0.31, 0.33), control: scale.point(0.23, 0.42))
    belly.addQuadCurve(to: scale.point(0.5, 0.36), control: scale.point(0.41, 0.25))
    belly.closeSubpath()
    context.fill(belly, with: .color(UtterTheme.penguinBelly))

    PetFace(eyeY: 0.42, eyeOffset: 0.11, mouthY: 0.52, ink: ink, drawsMouth: false)
      .draw(expression, in: &context, side: side)
    PetBeak(y: 0.47, color: UtterTheme.petBeak, ink: ink)
      .draw(expression.mouth, in: context, scale: scale)
  }
}
