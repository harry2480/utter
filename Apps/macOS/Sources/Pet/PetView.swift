import SwiftUI
import UtterCore

/// 状態に合わせて顔つきと動きが変わる小さなペット（PET-01, PET-04, #318）。
///
/// 画像ファイルを使わず、ベクターで描く。装飾なので VoiceOver では読み上げない（状態の文言は HUD が持つ）。
/// 「視差効果を減らす」のときは動かさず、顔つきだけを変える。動きは状態が変わった時刻から始めるため、
/// どの動きも元の姿勢から始まる。動いている間は `size` の枠から `PetMotion.maximumOverflow` の分だけ
/// はみ出すため、置く側（#320・#321）で余白を取る。
struct PetView: View {
  let kind: PetKind
  let mood: PetMood
  /// ペットの一辺（pt）
  var size: Double = PetSize.medium.points

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// 今の状態になった時刻（動きの起点）
  @State private var moodStartedAt = Date.now

  var body: some View {
    let appearance = PetAppearance(mood: mood, reduceMotion: reduceMotion)
    // 毎フレーム変わるのは姿勢だけなので、描画（PetFigureView）は顔つきが変わるときだけやり直す
    TimelineView(
      .animation(minimumInterval: 1 / 60, paused: appearance.motion == .still)
    ) { timeline in
      let pose = appearance.motion.pose(at: timeline.date.timeIntervalSince(moodStartedAt))
      PetFigureView(kind: kind, expression: appearance.expression)
        .scaleEffect(x: 1, y: pose.squash, anchor: .bottom)
        .rotationEffect(.degrees(pose.rotationDegrees), anchor: .bottom)
        .offset(x: pose.offsetX * size, y: pose.offsetY * size)
    }
    .frame(width: size, height: size)
    .onChange(of: mood) { moodStartedAt = .now }
    .accessibilityHidden(true)
  }
}

/// ペットの絵。種類と顔つきが同じなら描き直さない
struct PetFigureView: View, Equatable {
  let kind: PetKind
  let expression: PetExpression

  var body: some View {
    Canvas { context, canvasSize in
      kind.figure.draw(expression, in: &context, side: min(canvasSize.width, canvasSize.height))
    }
  }
}

/// 種類ごとの描画（#318）。一辺 `side` の正方形に描く。顔の部品は `PetFace` で共通に描く
protocol PetFigure: Sendable {
  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double)
}

extension PetKind {
  /// この種類の描画
  var figure: any PetFigure {
    switch self {
    case .cat: CatFigure()
    case .dog: DogFigure()
    case .chick: ChickFigure()
    case .slime: SlimeFigure()
    }
  }
}

/// 一辺を 1 とした座標で描くための小さな道具
struct PetCanvasScale {
  let side: Double

  func point(_ x: Double, _ y: Double) -> CGPoint {
    CGPoint(x: x * side, y: y * side)
  }

  func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
    CGRect(x: x * side, y: y * side, width: width * side, height: height * side)
  }

  /// 中心と幅・高さで決める楕円
  func ellipse(center x: Double, _ y: Double, width: Double, height: Double) -> Path {
    Path(ellipseIn: rect(x - width / 2, y - height / 2, width, height))
  }

  func lineWidth(_ width: Double) -> StrokeStyle {
    StrokeStyle(lineWidth: width * side, lineCap: .round, lineJoin: .round)
  }
}

/// 顔の部品（目・口・頬）。種類によらず共通に描く
struct PetFace {
  /// 目の高さ
  var eyeY: Double
  /// 左右の目の中心の間隔の半分
  var eyeOffset: Double
  /// 口の高さ
  var mouthY: Double
  /// 線と目の色
  var ink: Color
  /// 口を描くか。くちばしのように種類の側で口を描くときは `false`
  var drawsMouth = true

  func draw(_ expression: PetExpression, in context: inout GraphicsContext, side: Double) {
    let scale = PetCanvasScale(side: side)
    if expression.blush {
      for x in [0.5 - eyeOffset - 0.05, 0.5 + eyeOffset + 0.05] {
        context.fill(
          scale.ellipse(center: x, mouthY - 0.01, width: 0.1, height: 0.05),
          with: .color(UtterTheme.petBlush.opacity(0.7)))
      }
    }
    for x in [0.5 - eyeOffset, 0.5 + eyeOffset] {
      drawEye(expression.eyes, x: x, in: &context, scale: scale)
    }
    if drawsMouth {
      drawMouth(expression.mouth, in: &context, scale: scale)
    }
  }

  private func drawEye(
    _ eyes: PetExpression.Eyes, x: Double, in context: inout GraphicsContext, scale: PetCanvasScale
  ) {
    let y = eyeY
    let stroke = scale.lineWidth(0.03)
    switch eyes {
    case .open, .wide:
      let (width, height) = eyes == .wide ? (0.1, 0.13) : (0.075, 0.095)
      context.fill(scale.ellipse(center: x, y, width: width, height: height), with: .color(ink))
      // 目の光
      context.fill(
        scale.ellipse(
          center: x + width * 0.2, y - height * 0.22, width: width * 0.35, height: width * 0.35),
        with: .color(UtterTheme.petEyeHighlight))
    case .focused:
      context.fill(
        Path(
          roundedRect: scale.rect(x - 0.05, y - 0.015, 0.1, 0.03), cornerRadius: 0.015 * scale.side),
        with: .color(ink))
    case .happy:
      var path = Path()
      path.move(to: scale.point(x - 0.045, y + 0.02))
      path.addQuadCurve(to: scale.point(x + 0.045, y + 0.02), control: scale.point(x, y - 0.05))
      context.stroke(path, with: .color(ink), style: stroke)
    case .dizzy:
      var path = Path()
      path.move(to: scale.point(x - 0.035, y - 0.035))
      path.addLine(to: scale.point(x + 0.035, y + 0.035))
      path.move(to: scale.point(x + 0.035, y - 0.035))
      path.addLine(to: scale.point(x - 0.035, y + 0.035))
      context.stroke(path, with: .color(ink), style: stroke)
    }
  }

  private func drawMouth(
    _ mouth: PetExpression.Mouth, in context: inout GraphicsContext, scale: PetCanvasScale
  ) {
    let y = mouthY
    let stroke = scale.lineWidth(0.025)
    switch mouth {
    case .small, .smile:
      // ω の形。笑うときは広く深く
      let (half, depth) = mouth == .smile ? (0.08, 0.06) : (0.055, 0.035)
      var path = Path()
      path.move(to: scale.point(0.5 - half, y))
      path.addQuadCurve(to: scale.point(0.5, y), control: scale.point(0.5 - half / 2, y + depth))
      path.addQuadCurve(
        to: scale.point(0.5 + half, y), control: scale.point(0.5 + half / 2, y + depth))
      context.stroke(path, with: .color(ink), style: stroke)
    case .open:
      let shape = scale.ellipse(center: 0.5, y + 0.025, width: 0.075, height: 0.07)
      context.fill(shape, with: .color(UtterTheme.petMouth))
      context.stroke(shape, with: .color(ink), style: stroke)
    case .wavy:
      var path = Path()
      path.move(to: scale.point(0.44, y + 0.015))
      for (index, x) in [0.47, 0.5, 0.53, 0.56].enumerated() {
        path.addLine(to: scale.point(x, index.isMultiple(of: 2) ? y - 0.005 : y + 0.025))
      }
      context.stroke(path, with: .color(ink), style: stroke)
    case .frown:
      var path = Path()
      path.move(to: scale.point(0.45, y + 0.035))
      path.addQuadCurve(to: scale.point(0.55, y + 0.035), control: scale.point(0.5, y - 0.025))
      context.stroke(path, with: .color(ink), style: stroke)
    }
  }
}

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

#Preview("全種類・全状態") {
  Grid(horizontalSpacing: 20, verticalSpacing: 16) {
    ForEach(PetKind.allCases, id: \.self) { kind in
      GridRow {
        Text(kind.displayName).font(.caption)
        ForEach(PetMood.allCases, id: \.self) { mood in
          PetView(kind: kind, mood: mood)
        }
      }
    }
  }
  .padding(32)
}

#Preview("ねこ・大きさ") {
  HStack(alignment: .bottom, spacing: 20) {
    ForEach(PetSize.allCases, id: \.self) { size in
      PetView(kind: .cat, mood: .done, size: size.points)
    }
  }
  .padding(32)
}

#Preview("ねこ・暗い背景") {
  HStack(spacing: 20) {
    ForEach(PetMood.allCases, id: \.self) { mood in
      PetView(kind: .cat, mood: mood)
    }
  }
  .padding(32)
  .background(UtterTheme.hudSurface)
}
