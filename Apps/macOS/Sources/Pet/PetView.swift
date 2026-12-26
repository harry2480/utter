import SwiftUI
import UtterCore

/// 状態に合わせて顔つきと動きが変わる小さなペット（PET-01, PET-04, #318）。
///
/// 組み込みのペットは画像ファイルを使わず、ベクターで描く。自作のペット（#333）は取り込んだ画像を描き、
/// 状態別の画像がなければ待機の画像、画像が読めなければ組み込みのペット（`kind`）で描く。動きはどちらも同じ。
/// 装飾なので VoiceOver では読み上げない（状態の文言は HUD が持つ）。
/// 「視差効果を減らす」のときは動かさず、顔つきだけを変える。動きは状態が変わった時刻から始めるため、
/// どの動きも元の姿勢から始まる。動いている間は `size` の枠から `PetMotion.maximumOverflow` の分だけ
/// はみ出すため、置く側（#320・#321）で余白を取る。
struct PetView: View {
  let kind: PetKind
  let mood: PetMood
  /// ペットの一辺（pt）
  var size: Double = PetSize.medium.points
  /// 自作のペット（#333）。組み込みのペットなら nil
  var custom: CustomPetID?
  /// 段階ごとの見た目（PET-06）。`nil` ならふつうの姿。自作のペットの画像には効かない
  var look: PetLook?
  /// 状態に合わせて動かすか。`false` なら顔つきだけを変える（部屋のように、ずっと出しておく場所で使う）
  var isAnimated = true

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.customPetImages) private var customPetImages
  /// 動きの起点（どの状態になった時刻か）。描画している状態と違えば、状態が変わったばかりとして起点から描く
  @State private var motionStart: (mood: PetMood, date: Date)?

  var body: some View {
    let appearance = PetAppearance(mood: mood, reduceMotion: reduceMotion || !isAnimated)
    // 画像は状態が変わったときだけ選び直す（毎フレームは選ばない）
    let artwork = PetArtwork.resolve(
      kind: kind, custom: custom, mood: mood, cache: customPetImages)
    // 毎フレーム変わるのは姿勢だけなので、描画（PetFigureView）は顔つきが変わるときだけやり直す
    TimelineView(
      .animation(minimumInterval: 1 / 60, paused: appearance.motion == .still)
    ) { timeline in
      let elapsed =
        motionStart.flatMap { $0.mood == mood ? timeline.date.timeIntervalSince($0.date) : nil }
        ?? 0
      let pose = appearance.motion.pose(at: elapsed)
      PetArtworkView(artwork: artwork, expression: appearance.expression, look: look)
        .scaleEffect(x: 1, y: pose.squash, anchor: .bottom)
        .rotationEffect(.degrees(pose.rotationDegrees), anchor: .bottom)
        .offset(x: pose.offsetX * size, y: pose.offsetY * size)
    }
    .frame(width: size, height: size)
    .onAppear { motionStart = (mood, .now) }
    .onChange(of: mood) { motionStart = (mood, .now) }
    .accessibilityHidden(true)
  }
}

/// ペットの絵。組み込みのペットは顔つきで描き分け、自作のペットは画像を枠に収めて下にそろえる（縦横比は変えない）
private struct PetArtworkView: View {
  let artwork: PetArtwork
  let expression: PetExpression
  let look: PetLook?

  var body: some View {
    switch artwork {
    case .figure(let kind):
      PetFigureView(kind: kind, expression: expression, look: look)
    case .image(let image):
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.high)
        .scaledToFit()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
  }
}

/// ペットの絵。種類・顔つき・段階が同じなら描き直さない
struct PetFigureView: View, Equatable {
  let kind: PetKind
  let expression: PetExpression
  var look: PetLook?

  var body: some View {
    Canvas { context, canvasSize in
      kind.draw(
        expression, look: look, in: &context, side: min(canvasSize.width, canvasSize.height))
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
    case .rabbit: RabbitFigure()
    case .fox: FoxFigure()
    case .penguin: PenguinFigure()
    case .dragon: DragonFigure()
    case .owl: OwlFigure()
    case .kotodama: KotodamaFigure()
    case .jelly: JellyFigure()
    case .ghost: GhostFigure()
    case .robot: RobotFigure.standard
    case .starRobot: RobotFigure.star
    case .monitorRobot: RobotFigure.monitor
    case .pinkRobot: RobotFigure.pink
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

  /// 塗って縁取る
  func draw(
    _ path: Path, fill: Color, ink: Color, width: Double = 0.03, in context: GraphicsContext
  ) {
    context.fill(path, with: .color(fill))
    context.stroke(path, with: .color(ink), style: lineWidth(width))
  }
}

/// 顔の部品（目・口・頬）。種類によらず共通に描く
struct PetFace {
  /// 目の高さ
  var eyeY: Double
  /// 左右の目の中心の間隔の半分
  var eyeOffset: Double
  /// 口の高さ。頬の高さの基準にもなる（口を描かないときも使う）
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

#Preview("全種類・全段階") {
  Grid(horizontalSpacing: 20, verticalSpacing: 16) {
    ForEach(PetKind.allCases, id: \.self) { kind in
      GridRow {
        ForEach(PetStage.allCases, id: \.self) { stage in
          PetView(kind: kind, mood: .idle, look: PetLook(stage: stage, finalForm: .longTalk))
        }
        PetView(kind: kind, mood: .idle, look: PetLook(stage: .final, finalForm: .shortTalk))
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

/// くちばし。口の代わりに描く（ひよこ・ペンギンなど）
struct PetBeak {
  /// 上のくちばしの付け根の高さ
  var y: Double
  var color: Color
  var ink: Color

  /// 口が開く顔つき（録音中・入力完了）では上下に大きく開け、もぐもぐ（整形中）では少し開けて
  /// 下に波線を添える。への字（失敗）は下に短い線を添える
  func draw(
    _ mouth: PetExpression.Mouth, in context: GraphicsContext, scale: PetCanvasScale
  ) {
    let gap: Double
    switch mouth {
    case .open, .smile: gap = 0.035
    case .wavy: gap = 0.015
    case .small, .frown: gap = 0
    }
    for (top, half) in [(y, 0.05), (y + 0.03 + gap, 0.04)] {
      var part = Path()
      part.move(to: scale.point(0.5 - half, top))
      part.addLine(to: scale.point(0.5 + half, top))
      part.addLine(to: scale.point(0.5, top + 0.04))
      part.closeSubpath()
      scale.draw(part, fill: color, ink: ink, width: 0.015, in: context)
    }
    let lineY = y + 0.12 + gap
    var line = Path()
    switch mouth {
    case .wavy:
      line.move(to: scale.point(0.44, lineY))
      for (index, x) in [0.47, 0.5, 0.53, 0.56].enumerated() {
        line.addLine(to: scale.point(x, index.isMultiple(of: 2) ? lineY - 0.02 : lineY))
      }
    case .frown:
      line.move(to: scale.point(0.46, lineY))
      line.addLine(to: scale.point(0.54, lineY))
    case .small, .open, .smile:
      return
    }
    context.stroke(line, with: .color(ink), style: scale.lineWidth(0.025))
  }
}
