import SwiftUI

// 組み込みのペット（PET-02, #318, #330）。一辺 1 の正方形の内側に描き、顔の部品は `PetFace` で共通に描く。
// 動きではみ出す量（`PetMotion.maximumOverflow`）は枠の内側に描く前提で決めている（テストで確かめる）。
// 種類を足すときはここに描画を足し、`PetKind` と `PetKind.figure` にケースを足す。

/// ねこ（#318）。茶トラの顔と体
struct CatFigure: PetFigure {
  private let fur = UtterTheme.catFur
  private let innerEar = UtterTheme.catInnerEar
  private let ink = UtterTheme.petInk

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let outline = scale.lineWidth(0.03)

    // 体
    let body = scale.ellipse(center: 0.5, 0.83, width: 0.56, height: 0.3)
    context.fill(body, with: .color(fur))
    context.stroke(body, with: .color(ink), style: outline)

    // 耳（外側と内側）
    for direction in [-1.0, 1.0] {
      var ear = Path()
      ear.move(to: scale.point(0.5 + direction * 0.33, 0.4))
      ear.addLine(to: scale.point(0.5 + direction * 0.27, 0.08))
      ear.addLine(to: scale.point(0.5 + direction * 0.06, 0.24))
      ear.closeSubpath()
      context.fill(ear, with: .color(fur))
      context.stroke(ear, with: .color(ink), style: outline)

      var inner = Path()
      inner.move(to: scale.point(0.5 + direction * 0.28, 0.33))
      inner.addLine(to: scale.point(0.5 + direction * 0.26, 0.16))
      inner.addLine(to: scale.point(0.5 + direction * 0.14, 0.25))
      inner.closeSubpath()
      context.fill(inner, with: .color(innerEar))
    }

    // 頭
    let head = scale.ellipse(center: 0.5, 0.47, width: 0.74, height: 0.58)
    context.fill(head, with: .color(fur))
    context.stroke(head, with: .color(ink), style: outline)

    // 額の縞
    var stripes = Path()
    for x in [0.44, 0.5, 0.56] {
      stripes.move(to: scale.point(x, 0.2))
      stripes.addLine(to: scale.point(x, 0.28))
    }
    context.stroke(stripes, with: .color(ink.opacity(0.45)), style: scale.lineWidth(0.025))

    // ひげ
    var whiskers = Path()
    for direction in [-1.0, 1.0] {
      for (fromY, toY) in [(0.55, 0.52), (0.59, 0.6)] {
        whiskers.move(to: scale.point(0.5 + direction * 0.2, fromY))
        whiskers.addLine(to: scale.point(0.5 + direction * 0.36, toY))
      }
    }
    context.stroke(whiskers, with: .color(ink.opacity(0.7)), style: scale.lineWidth(0.015))

    // 鼻
    var nose = Path()
    nose.move(to: scale.point(0.47, 0.535))
    nose.addLine(to: scale.point(0.53, 0.535))
    nose.addLine(to: scale.point(0.5, 0.57))
    nose.closeSubpath()
    context.fill(nose, with: .color(UtterTheme.petNose))

    PetFace(eyeY: 0.45, eyeOffset: 0.13, mouthY: 0.58, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// いぬ（#330）。たれ耳の茶色いいぬ
struct DogFigure: PetFigure {
  private let fur = UtterTheme.dogFur
  private let ink = UtterTheme.petInk

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let outline = scale.lineWidth(0.03)

    // 体
    let body = scale.ellipse(center: 0.5, 0.83, width: 0.56, height: 0.3)
    context.fill(body, with: .color(fur))
    context.stroke(body, with: .color(ink), style: outline)

    // 頭
    let head = scale.ellipse(center: 0.5, 0.46, width: 0.7, height: 0.6)
    context.fill(head, with: .color(fur))
    context.stroke(head, with: .color(ink), style: outline)

    // たれ耳（頭の横に垂らす）
    for direction in [-1.0, 1.0] {
      var ear = Path()
      ear.move(to: scale.point(0.5 + direction * 0.22, 0.22))
      ear.addQuadCurve(
        to: scale.point(0.5 + direction * 0.33, 0.58),
        control: scale.point(0.5 + direction * 0.44, 0.24))
      ear.addQuadCurve(
        to: scale.point(0.5 + direction * 0.2, 0.3),
        control: scale.point(0.5 + direction * 0.22, 0.5))
      ear.closeSubpath()
      context.fill(ear, with: .color(UtterTheme.dogEar))
      context.stroke(ear, with: .color(ink), style: outline)
    }

    // 口のまわりと鼻
    context.fill(
      scale.ellipse(center: 0.5, 0.6, width: 0.32, height: 0.2), with: .color(UtterTheme.dogMuzzle))
    context.fill(
      scale.ellipse(center: 0.5, 0.545, width: 0.09, height: 0.06),
      with: .color(UtterTheme.dogNose))

    PetFace(eyeY: 0.42, eyeOffset: 0.13, mouthY: 0.6, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}

/// ひよこ（#330）。丸い体にくちばし。口の代わりにくちばしを開け閉めする
struct ChickFigure: PetFigure {
  private let ink = UtterTheme.petInk

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    let outline = scale.lineWidth(0.03)
    let beakColor = GraphicsContext.Shading.color(UtterTheme.chickBeak)

    // 足
    var feet = Path()
    for x in [0.42, 0.58] {
      feet.move(to: scale.point(x, 0.88))
      feet.addLine(to: scale.point(x, 0.96))
      feet.move(to: scale.point(x - 0.04, 0.96))
      feet.addLine(to: scale.point(x + 0.04, 0.96))
    }
    context.stroke(feet, with: beakColor, style: scale.lineWidth(0.03))

    // 頭の毛
    var tuft = Path()
    tuft.move(to: scale.point(0.5, 0.25))
    tuft.addQuadCurve(to: scale.point(0.46, 0.1), control: scale.point(0.42, 0.18))
    tuft.move(to: scale.point(0.5, 0.25))
    tuft.addQuadCurve(to: scale.point(0.56, 0.12), control: scale.point(0.58, 0.2))
    context.stroke(tuft, with: .color(ink), style: scale.lineWidth(0.025))

    // 体
    let body = scale.ellipse(center: 0.5, 0.58, width: 0.72, height: 0.66)
    context.fill(body, with: .color(UtterTheme.chickBody))
    context.stroke(body, with: .color(ink), style: outline)

    // 羽
    for direction in [-1.0, 1.0] {
      var wing = Path()
      wing.move(to: scale.point(0.5 + direction * 0.3, 0.56))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.26, 0.78),
        control: scale.point(0.5 + direction * 0.42, 0.7))
      wing.addQuadCurve(
        to: scale.point(0.5 + direction * 0.3, 0.56),
        control: scale.point(0.5 + direction * 0.22, 0.64))
      wing.closeSubpath()
      context.fill(wing, with: .color(UtterTheme.chickWing))
      context.stroke(wing, with: .color(ink), style: scale.lineWidth(0.02))
    }

    PetFace(eyeY: 0.48, eyeOffset: 0.12, mouthY: 0.6, ink: ink, drawsMouth: false)
      .draw(expression, in: &context, side: side)
    drawBeak(expression.mouth, in: &context, scale: scale, shading: beakColor)
  }

  /// くちばし。口が開く顔つき（録音中・入力完了）では上下に大きく開け、もぐもぐ（整形中）では少し開けて
  /// 下に波線を添える。への字（失敗）は下に短い線を添える
  private func drawBeak(
    _ mouth: PetExpression.Mouth, in context: inout GraphicsContext, scale: PetCanvasScale,
    shading: GraphicsContext.Shading
  ) {
    let gap: Double
    switch mouth {
    case .open, .smile: gap = 0.035
    case .wavy: gap = 0.015
    case .small, .frown: gap = 0
    }
    var upper = Path()
    upper.move(to: scale.point(0.45, 0.56))
    upper.addLine(to: scale.point(0.55, 0.56))
    upper.addLine(to: scale.point(0.5, 0.6))
    upper.closeSubpath()
    var lower = Path()
    lower.move(to: scale.point(0.46, 0.6 + gap - 0.01))
    lower.addLine(to: scale.point(0.54, 0.6 + gap - 0.01))
    lower.addLine(to: scale.point(0.5, 0.63 + gap))
    lower.closeSubpath()
    for part in [upper, lower] {
      context.fill(part, with: shading)
      context.stroke(part, with: .color(ink), style: scale.lineWidth(0.015))
    }
    let y = 0.68 + gap
    var line = Path()
    switch mouth {
    case .wavy:
      line.move(to: scale.point(0.44, y))
      for (index, x) in [0.47, 0.5, 0.53, 0.56].enumerated() {
        line.addLine(to: scale.point(x, index.isMultiple(of: 2) ? y - 0.02 : y))
      }
    case .frown:
      line.move(to: scale.point(0.46, y))
      line.addLine(to: scale.point(0.54, y))
    case .small, .open, .smile:
      return
    }
    context.stroke(line, with: .color(ink), style: scale.lineWidth(0.025))
  }
}

/// スライム（#330）。しずくの形の青いスライム
struct SlimeFigure: PetFigure {
  private let ink = UtterTheme.slimeInk

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)

    // 体（上がとがったしずく形。下は少し平ら）
    var body = Path()
    body.move(to: scale.point(0.5, 0.14))
    body.addCurve(
      to: scale.point(0.9, 0.8), control1: scale.point(0.62, 0.32),
      control2: scale.point(0.92, 0.52))
    body.addQuadCurve(to: scale.point(0.1, 0.8), control: scale.point(0.5, 1.02))
    body.addCurve(
      to: scale.point(0.5, 0.14), control1: scale.point(0.08, 0.52),
      control2: scale.point(0.38, 0.32))
    body.closeSubpath()
    context.fill(body, with: .color(UtterTheme.slimeBody))
    context.stroke(body, with: .color(ink), style: scale.lineWidth(0.03))

    // 光
    context.fill(
      scale.ellipse(center: 0.37, 0.43, width: 0.1, height: 0.16),
      with: .color(UtterTheme.slimeShine.opacity(0.85)))

    PetFace(eyeY: 0.6, eyeOffset: 0.13, mouthY: 0.71, ink: ink)
      .draw(expression, in: &context, side: side)
  }
}
