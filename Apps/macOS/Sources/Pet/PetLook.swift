import SwiftUI
import UtterCore
import UtterPersistence

/// ペットの段階ごとの見た目（PET-06）。`nil` で描くと、育ち具合によらないふつうの姿（ペットの一覧など）
struct PetLook: Hashable, Sendable {
  let stage: PetStage
  /// 最終進化の姿。最終進化でなければ `nil`
  let finalForm: PetFinalForm?
  /// 付けている着せ替え（PET-08）
  let outfit: Set<PetItem>

  init(stage: PetStage, finalForm: PetFinalForm? = nil, outfit: Set<PetItem> = []) {
    self.stage = stage
    self.outfit = outfit
    self.finalForm = stage == .final ? finalForm ?? .shortTalk : nil
  }

  /// 画面に出す姿。前の段階に戻していれば、その段階の姿
  init(record: PetGrowthRecord, outfit: Set<PetItem> = []) {
    self.init(stage: record.shownStage, finalForm: record.growth.finalForm, outfit: outfit)
  }

  /// 体の大きさ。足元をそろえて縮める。枠からはみ出さないよう、いちばん大きくて 1
  fileprivate var scale: Double {
    switch stage {
    case .baby: 0.8
    case .growing: 0.9
    case .mature, .final: 1
    }
  }
}

extension PetKind {
  /// その段階の姿の名前（PET-06）
  func formName(_ look: PetLook) -> String {
    switch look.stage {
    case .baby: "こども" + displayName
    case .growing: displayName
    case .mature: "おとな" + displayName
    case .final: finalFormName(look.finalForm ?? .shortTalk)
    }
  }

  private func finalFormName(_ form: PetFinalForm) -> String {
    let isLong = form == .longTalk
    return switch self {
    case .cat: isLong ? "うたねこ" : "はっぱねこ"
    case .dog: isLong ? "こえいぬ" : "こもれびいぬ"
    case .chick: isLong ? "さえずりどり" : "わかばどり"
    case .slime: isLong ? "しおさいスライム" : "つゆくさスライム"
    case .rabbit: isLong ? "ひびきうさぎ" : "くさぶえうさぎ"
    case .fox: isLong ? "ことばぎつね" : "もりのきつね"
    case .penguin: isLong ? "こだまペンギン" : "みなもペンギン"
    case .dragon: isLong ? "とどろきりゅう" : "しんりょくりゅう"
    case .owl: isLong ? "よるのかたりべ" : "もりのけんじゃ"
    case .kotodama: isLong ? "ひびきのことだま" : "めばえのことだま"
    case .jelly: isLong ? "なみうちスライム" : "あさつゆスライム"
    case .ghost: isLong ? "ささやきおばけ" : "ひだまりおばけ"
    case .robot: isLong ? "でんぱロボ" : "わかばロボ"
    case .starRobot: isLong ? "ながれぼしロボ" : "よつばロボ"
    case .monitorRobot: isLong ? "ほうそうロボ" : "こもれびロボ"
    case .pinkRobot: isLong ? "うたうロボ" : "はなびらロボ"
    }
  }

  /// 段階の姿で描く。体と顔はふつうの姿と同じ絵を使い、しっぽと飾りを重ねる
  func draw(
    _ expression: PetExpression, look: PetLook?, in context: inout GraphicsContext, side: Double
  ) {
    guard let look else {
      figure.draw(expression, in: &context, side: side)
      return
    }
    var context = context
    // 体の色と服は、体の形からはみ出さない
    if look.outfit.contains(where: { $0.slot != .color && $0.slot != .clothes }) {
      // 帽子や羽が枠からはみ出さないよう、上下左右に少しずつ余白を取る
      context.translateBy(x: side * 0.08, y: side * 0.1)
      context.scaleBy(x: 0.84, y: 0.84)
    }
    context.translateBy(x: side * (1 - look.scale) / 2, y: side * (1 - look.scale))
    context.scaleBy(x: look.scale, y: look.scale)
    let ornament = PetOrnament(kind: self, scale: PetCanvasScale(side: side))
    let outfit = PetOutfitPainter(kind: self, scale: ornament.scale, headY: ornament.headY)
    outfit.drawBehind(look.outfit, in: context)
    PetOutfitPainter.drawTinted(PetOutfitPainter.tint(look.outfit), in: context) { body in
      if look.stage >= .growing { ornament.drawTail(in: body) }
      figure.draw(expression, in: &body, side: side)
    }
    if look.stage >= .mature { ornament.drawMatureMarks(in: context) }
    outfit.drawClothes(look.outfit, in: context) {
      figure.draw(expression, in: &$0, side: side)
    }
    if let finalForm = look.finalForm {
      // 着せ替えと重なる飾りは出さない
      let slots = Set(look.outfit.map(\.slot))
      ornament.drawFinalMarks(
        finalForm, showsScarf: !slots.contains(.clothes), showsHead: !slots.contains(.head),
        in: context)
    }
    outfit.drawFront(look.outfit, in: context)
  }
}

/// 段階ごとに重ねる飾り（PET-06）。成長期からしっぽ、成熟期から額のしるしと胸の毛、最終進化で首巻きと頭の飾り
private struct PetOrnament {
  let kind: PetKind
  let scale: PetCanvasScale

  private var ink: Color {
    switch kind {
    case .slime: UtterTheme.slimeInk
    case .penguin: UtterTheme.penguinInk
    case .kotodama: UtterTheme.kotodamaInk
    case .jelly: UtterTheme.jellyInk
    case .ghost: UtterTheme.ghostInk
    case .cat, .dog, .chick, .rabbit, .fox, .dragon, .owl, .robot, .starRobot, .monitorRobot,
      .pinkRobot:
      UtterTheme.petInk
    }
  }

  /// 胸の毛としっぽがあるか
  private var isFurry: Bool {
    switch kind {
    case .cat, .dog, .rabbit, .fox, .dragon: true
    case .chick, .slime, .penguin, .owl, .kotodama, .jelly, .ghost, .robot, .starRobot,
      .monitorRobot, .pinkRobot:
      false
    }
  }

  /// 額のしるしの中心の高さ。目より上に置く
  private var markY: Double {
    switch kind {
    case .cat: 0.32
    case .dog: 0.29
    case .chick: 0.35
    case .slime: 0.47
    case .rabbit: 0.4
    case .fox: 0.31
    case .penguin: 0.27
    case .dragon: 0.29
    case .owl: 0.28
    case .kotodama: 0.33
    case .jelly: 0.44
    case .ghost: 0.31
    case .robot, .starRobot, .monitorRobot, .pinkRobot: 0.28
    }
  }

  /// 頭の飾りを置く高さ。枠の上に届かないところまで下げる
  var headY: Double {
    switch kind {
    case .cat, .dog, .fox, .penguin, .dragon, .owl, .kotodama: 0.22
    case .chick: 0.27
    case .slime: 0.26
    case .rabbit, .jelly: 0.32
    case .ghost, .robot, .starRobot, .monitorRobot, .pinkRobot: 0.24
    }
  }

  func drawTail(in context: GraphicsContext) {
    switch kind {
    case .cat: drawCurledTail(UtterTheme.catFur, in: context)
    case .dog: drawCurledTail(UtterTheme.dogFur, in: context)
    case .rabbit:
      scale.draw(
        scale.ellipse(center: 0.79, 0.86, width: 0.14, height: 0.14), fill: UtterTheme.petChest,
        ink: ink, width: 0.025, in: context)
    case .fox: drawBushyTail(in: context)
    case .dragon: drawPointedTail(in: context)
    default: break
    }
  }

  private func drawCurledTail(_ color: Color, in context: GraphicsContext) {
    var path = Path()
    path.move(to: scale.point(0.74, 0.88))
    path.addQuadCurve(to: scale.point(0.91, 0.66), control: scale.point(0.97, 0.88))
    context.stroke(path, with: .color(ink), style: scale.lineWidth(0.11))
    context.stroke(path, with: .color(color), style: scale.lineWidth(0.06))
  }

  /// きつねの、先の白い太いしっぽ
  private func drawBushyTail(in context: GraphicsContext) {
    var tail = Path()
    tail.move(to: scale.point(0.74, 0.9))
    tail.addQuadCurve(to: scale.point(0.93, 0.58), control: scale.point(1.0, 0.86))
    tail.addQuadCurve(to: scale.point(0.76, 0.76), control: scale.point(0.8, 0.64))
    tail.closeSubpath()
    scale.draw(tail, fill: UtterTheme.foxFur, ink: ink, in: context)
    var tip = Path()
    tip.move(to: scale.point(0.945, 0.68))
    tip.addQuadCurve(to: scale.point(0.925, 0.61), control: scale.point(0.945, 0.64))
    tip.addQuadCurve(to: scale.point(0.845, 0.68), control: scale.point(0.87, 0.64))
    tip.closeSubpath()
    context.fill(tip, with: .color(UtterTheme.foxWhite))
  }

  /// ちびりゅうの、先のとがったしっぽ
  private func drawPointedTail(in context: GraphicsContext) {
    var tail = Path()
    tail.move(to: scale.point(0.72, 0.92))
    tail.addQuadCurve(to: scale.point(0.94, 0.68), control: scale.point(0.97, 0.94))
    tail.addLine(to: scale.point(0.86, 0.75))
    tail.addQuadCurve(to: scale.point(0.74, 0.8), control: scale.point(0.86, 0.82))
    tail.closeSubpath()
    scale.draw(tail, fill: UtterTheme.dragonSkin, ink: ink, in: context)
  }

  func drawMatureMarks(in context: GraphicsContext) {
    if isFurry {
      // うさぎは頭が低いため、あごに重ならないよう下げる
      let top = kind == .rabbit ? 0.78 : 0.74
      var chest = Path()
      chest.move(to: scale.point(0.36, top))
      chest.addQuadCurve(to: scale.point(0.5, top + 0.08), control: scale.point(0.42, top + 0.14))
      chest.addQuadCurve(to: scale.point(0.64, top), control: scale.point(0.58, top + 0.14))
      chest.addQuadCurve(to: scale.point(0.36, top), control: scale.point(0.5, top + 0.06))
      fill(chest, UtterTheme.petChest, in: context)
    }
    var mark = Path()
    mark.move(to: scale.point(0.5, markY - 0.05))
    mark.addLine(to: scale.point(0.54, markY))
    mark.addLine(to: scale.point(0.5, markY + 0.05))
    mark.addLine(to: scale.point(0.46, markY))
    mark.closeSubpath()
    fill(mark, UtterTheme.petMark, in: context)
  }

  func drawFinalMarks(
    _ form: PetFinalForm, showsScarf: Bool, showsHead: Bool, in context: GraphicsContext
  ) {
    if showsScarf { drawScarf(form, in: context) }
    guard showsHead else { return }
    switch form {
    case .longTalk: drawNote(in: context)
    case .shortTalk: drawLeaves(in: context)
    }
  }

  /// 首巻きと留め具
  private func drawScarf(_ form: PetFinalForm, in context: GraphicsContext) {
    // ことだまは体の下が細いため、はみ出さないよう少し上げる
    let scarfY = kind == .kotodama ? 0.74 : 0.77
    var scarf = Path()
    scarf.move(to: scale.point(0.28, scarfY))
    scarf.addQuadCurve(to: scale.point(0.72, scarfY), control: scale.point(0.5, scarfY + 0.12))
    context.stroke(
      scarf,
      with: .color(form == .longTalk ? UtterTheme.petScarfLong : UtterTheme.petScarfShort),
      style: scale.lineWidth(0.06))
    if let robot = kind.figure as? RobotFigure {
      // ロボは見分けになる胸のしるしを隠さないよう、留め具の代わりにする
      robot.drawChestMark(in: context, scale: scale)
    } else {
      fill(
        scale.ellipse(center: 0.5, scarfY + 0.07, width: 0.1, height: 0.1), UtterTheme.petClasp,
        in: context)
    }
  }

  /// 長く話す姿の、頭の音符
  private func drawNote(in context: GraphicsContext) {
    // ひよこは頭の毛、ふくろうは額のしるし、ロボはアンテナと重ならないよう右に置く
    let x =
      switch kind {
      case .chick: 0.68
      case .owl: 0.58
      case .robot, .starRobot, .pinkRobot: 0.64
      default: 0.49
      }
    var stem = Path()
    stem.move(to: scale.point(x + 0.04, headY - 0.03))
    stem.addLine(to: scale.point(x + 0.04, headY - 0.17))
    stem.addQuadCurve(
      to: scale.point(x + 0.11, headY - 0.09), control: scale.point(x + 0.11, headY - 0.15))
    context.stroke(stem, with: .color(ink), style: scale.lineWidth(0.025))
    fill(
      scale.ellipse(center: x, headY - 0.03, width: 0.1, height: 0.075), UtterTheme.petMark,
      in: context)
  }

  /// こまめに話す姿の、頭の双葉
  private func drawLeaves(in context: GraphicsContext) {
    // 頭の真ん中にアンテナがあるロボは、横に置く
    let x =
      switch kind {
      case .robot, .starRobot, .pinkRobot: 0.28
      default: 0.5
      }
    // 2本のアンテナの間に置くモニターロボは、葉を細くする
    let spread = kind == .monitorRobot ? 0.8 : 1
    for (tipX, tipY) in [
      (x - 0.1 * spread, headY - 0.15), (x + 0.12 * spread, headY - 0.13),
    ] {
      var leaf = Path()
      leaf.move(to: scale.point(x, headY))
      leaf.addQuadCurve(to: scale.point(tipX, tipY), control: scale.point(tipX, headY - 0.02))
      leaf.addQuadCurve(to: scale.point(x, headY), control: scale.point(x, tipY))
      fill(leaf, UtterTheme.petLeaf, in: context)
    }
  }

  private func fill(_ path: Path, _ color: Color, in context: GraphicsContext) {
    context.fill(path, with: .color(color))
    context.stroke(path, with: .color(ink), style: scale.lineWidth(0.02))
  }
}
