import SwiftUI
import UtterCore

/// 絵の中だけで使う色。ほかの画面と共有しないため、`UtterTheme` には入れない
private func rgb(_ hex: UInt32) -> Color { Color(SRGBColor(hex)) }

/// 部屋の時間帯。空の色と明るさが変わるだけで、育成には関係しない（PET-10）
enum PetRoomTime: Hashable, CaseIterable {
  case day, evening, night

  var sky: (air: Color, light: Color, hill: Color) {
    switch self {
    case .day: (rgb(0x9BD3F5), rgb(0xFFF2B8), rgb(0x8FCB8A))
    case .evening: (rgb(0xF6B27A), rgb(0xFFE08A), rgb(0x9A8A5A))
    case .night: (rgb(0x27315E), rgb(0xF6E9A8), rgb(0x2F4A4A))
    }
  }
}

/// 家具の絵（PET-10）。ペットと同じく画像を使わず、一辺を 1 とした座標の図形で描く。
/// 名前は画面の側で付けるため、読み上げからは外す
struct PetFurnitureView: View {
  let furniture: PetFurniture
  let size: Double
  var time = PetRoomTime.day

  var body: some View {
    Canvas { context, canvasSize in
      let side = min(canvasSize.width, canvasSize.height)
      if furniture.size == 0 {
        let frame = CGRect(x: 0, y: 0, width: side, height: side).insetBy(
          dx: side * 0.08, dy: side * 0.08)
        let tile = Path(roundedRect: frame, cornerRadius: side * 0.06)
        var inside = context
        inside.clip(to: tile)
        PetRoomSurface.draw(furniture, in: frame, unit: frame.width * 0.625, context: inside)
        context.stroke(tile, with: .color(UtterTheme.petInk), lineWidth: side * 0.03)
      } else {
        PetFurniturePainter(context: context, scale: PetCanvasScale(side: side), time: time)
          .draw(furniture)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// 壁紙と床の模様。`unit` は模様の大きさの基準
enum PetRoomSurface {
  static func draw(
    _ surface: PetFurniture, in frame: CGRect, unit: Double, context: GraphicsContext
  ) {
    var context = context
    context.clip(to: Path(frame))
    let colors = colors(surface)
    context.fill(Path(frame), with: .color(colors.base))
    var pattern = Path()
    /// 縦の線を `step` おきに引く。端のすぐ近くには引かない
    func columns(_ step: Double, width: Double) {
      for x in stride(from: frame.minX + step, to: frame.maxX - step * 0.1, by: step) {
        pattern.addRect(CGRect(x: x - width / 2, y: frame.minY, width: width, height: frame.height))
      }
    }
    func rows(_ step: Double, width: Double) {
      for y in stride(from: frame.minY + step, to: frame.maxY - step * 0.1, by: step) {
        pattern.addRect(CGRect(x: frame.minX, y: y - width / 2, width: frame.width, height: width))
      }
    }
    /// 互い違いに並べる
    func scatter(_ step: Double, _ add: (CGPoint) -> Void) {
      for (row, y) in stride(from: frame.minY + step / 2, to: frame.maxY, by: step).enumerated() {
        let shift = row.isMultiple(of: 2) ? 0.35 : 0.85
        for x in stride(from: frame.minX + step * shift, to: frame.maxX, by: step) {
          add(CGPoint(x: x, y: y))
        }
      }
    }
    switch surface {
    case .stripedWallpaper: columns(unit * 0.4, width: unit * 0.2)
    case .skyWallpaper:
      scatter(unit * 0.8) { center in
        for (offset, size) in [(-0.14, 0.16), (0, 0.24), (0.15, 0.17)] {
          pattern.addEllipse(
            in: CGRect(
              x: center.x + (offset - size / 2) * unit, y: center.y - size / 2 * unit,
              width: size * unit, height: size * 0.8 * unit))
        }
      }
    case .nightWallpaper:
      scatter(unit * 0.6) { pattern.addPath(PetCanvasScale.star(center: $0, radius: unit * 0.09)) }
    case .woodFloor:
      columns(unit * 0.4, width: unit * 0.025)
    case .tatamiFloor: columns(unit * 0.8, width: unit * 0.06)
    case .tileFloor:
      columns(unit * 0.4, width: unit * 0.025)
      rows(unit * 0.4, width: unit * 0.025)
    case .grassFloor:
      scatter(unit * 0.4) { center in
        for lean in [-0.05, 0, 0.05] {
          pattern.move(to: CGPoint(x: center.x - unit * 0.02, y: center.y + unit * 0.05))
          pattern.addLine(to: CGPoint(x: center.x + unit * lean, y: center.y - unit * 0.07))
          pattern.addLine(to: CGPoint(x: center.x + unit * 0.02, y: center.y + unit * 0.05))
        }
      }
    default: break
    }
    context.fill(pattern, with: .color(colors.pattern))
  }

  private static func colors(_ surface: PetFurniture) -> (base: Color, pattern: Color) {
    switch surface {
    case .skyWallpaper: (rgb(0xCFE3F3), rgb(0xF4FAFF))
    case .stripedWallpaper: (rgb(0xE7D9EE), rgb(0xD8C5E3))
    case .nightWallpaper: (rgb(0x4A5080), rgb(0xFCE38A))
    case .woodFloor: (rgb(0xC99B6D), rgb(0xA97B4F))
    case .tatamiFloor: (rgb(0xC9CC92), rgb(0x6F7A3E))
    case .tileFloor: (rgb(0xDDE4EA), rgb(0xB3BEC9))
    case .grassFloor: (rgb(0x93C283), rgb(0x5DA06A))
    default: (rgb(0xEFE3D2), .clear)
    }
  }
}

extension PetCanvasScale {
  /// 上を向いた星
  static func star(center: CGPoint, radius: Double) -> Path {
    var path = Path()
    path.addLines(
      (0..<10).map { index in
        let angle = Double(index) * .pi / 5 - .pi / 2
        let length = index.isMultiple(of: 2) ? radius : radius * 0.45
        return CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
      })
    path.closeSubpath()
    return path
  }
}

/// 床と壁に置く家具
private struct PetFurniturePainter {
  let context: GraphicsContext
  let scale: PetCanvasScale
  let time: PetRoomTime

  private let ink = UtterTheme.petInk
  private let wood = rgb(0xA5744E)
  private let darkWood = rgb(0x6B4A32)
  private let cream = rgb(0xFFF6EA)
  private let gold = rgb(0xF0C05A)
  private let leaf = rgb(0x6DAF75)

  init(context: GraphicsContext, scale: PetCanvasScale, time: PetRoomTime) {
    self.context = context
    self.scale = scale
    self.time = time
  }

  func draw(_ furniture: PetFurniture) {
    switch furniture {
    case .bed:
      fill(box(0.06, 0.34, 0.1, 0.56, 0.03), wood)
      fill(box(0.84, 0.5, 0.1, 0.4, 0.03), wood)
      fill(box(0.08, 0.58, 0.84, 0.24, 0.05), .white)
      fill(box(0.36, 0.53, 0.56, 0.27, 0.06), rgb(0x7DB8F0))
      line([(0.4, 0.62), (0.88, 0.62)], cream, 0.03)
      fill(box(0.14, 0.48, 0.21, 0.14, 0.06), cream)
    case .sofa:
      let red = rgb(0xD8694F)
      let light = rgb(0xE58B73)
      fill(box(0.14, 0.32, 0.72, 0.46, 0.1), red)
      fill(box(0.2, 0.58, 0.6, 0.26, 0.05), light)
      line([(0.5, 0.61), (0.5, 0.81)], ink, 0.02)
      fill(box(0.05, 0.48, 0.18, 0.4, 0.08), light)
      fill(box(0.77, 0.48, 0.18, 0.4, 0.08), light)
    case .desk:
      fill(box(0.12, 0.54, 0.08, 0.37, 0.01), wood)
      fill(box(0.6, 0.54, 0.3, 0.37, 0.02), wood)
      line([(0.6, 0.72), (0.9, 0.72)], ink, 0.025)
      line([(0.72, 0.63), (0.78, 0.63)], ink, 0.025)
      line([(0.72, 0.81), (0.78, 0.81)], ink, 0.025)
      fill(box(0.05, 0.45, 0.9, 0.1, 0.02), rgb(0xC08A58))
      // 上の本とペン立て
      fill(box(0.62, 0.38, 0.24, 0.07, 0.01), rgb(0x7DB8F0), 0.02)
      line([(0.24, 0.34), (0.22, 0.24)], gold, 0.03)
      line([(0.28, 0.34), (0.31, 0.22)], rgb(0xF07A8C), 0.03)
      fill(box(0.2, 0.33, 0.12, 0.12, 0.01), leaf, 0.02)
    case .computer:
      fill(box(0.43, 0.62, 0.14, 0.18, 0.01), rgb(0x8E94A3))
      fill(box(0.12, 0.14, 0.76, 0.52, 0.05), rgb(0x3C4356))
      fill(box(0.18, 0.2, 0.64, 0.4, 0.02), rgb(0x7DD3FC), 0)
      line([(0.27, 0.31), (0.53, 0.31)], ink, 0.035)
      line([(0.27, 0.4), (0.68, 0.4)], ink, 0.035)
      line([(0.27, 0.49), (0.44, 0.49)], ink, 0.035)
      fill(box(0.24, 0.8, 0.52, 0.1, 0.03), rgb(0xC9CED8))
    case .plant:
      for (tipX, tipY, bend) in [(0.18, 0.24, 0.1), (0.82, 0.16, 0.9), (0.5, 0.06, 0.34)] {
        var path = Path()
        path.move(to: scale.point(0.5, 0.62))
        path.addQuadCurve(to: scale.point(tipX, tipY), control: scale.point(bend, 0.5))
        path.addQuadCurve(to: scale.point(0.5, 0.62), control: scale.point(0.56, 0.24))
        fill(path, leaf)
      }
      fill(polygon((0.31, 0.6), (0.69, 0.6), (0.63, 0.92), (0.37, 0.92)), rgb(0xD8895C))
    case .bookshelf:
      fill(box(0.13, 0.05, 0.74, 0.89, 0.03), wood)
      let colors: [UInt32] = [0xF07A8C, 0x7DB8F0, 0xFCE38A, 0x8FCB8A, 0xB58CF0]
      for row in 0..<3 {
        let floor = 0.33 + Double(row) * 0.285
        fill(box(0.19, floor - 0.225, 0.62, 0.225, 0.01), darkWood, 0)
        for column in 0..<6 where (row + column) % 5 != 3 {
          let height = 0.15 + Double((row + column * 2) % 3) * 0.025
          fill(
            box(0.215 + Double(column) * 0.095, floor - height, 0.075, height, 0.005),
            rgb(colors[(row * 2 + column) % colors.count]), 0.012)
        }
      }
    case .rug:
      fill(oval(0.5, 0.72, 0.94, 0.4), rgb(0xE9C6A0))
      context.stroke(
        oval(0.5, 0.72, 0.74, 0.29), with: .color(rgb(0xC8553D)), style: scale.lineWidth(0.03))
      context.stroke(
        oval(0.5, 0.72, 0.44, 0.16), with: .color(.white), style: scale.lineWidth(0.03))
    case .trophy:
      context.stroke(oval(0.25, 0.32, 0.26, 0.26), with: .color(ink), style: scale.lineWidth(0.04))
      context.stroke(oval(0.75, 0.32, 0.26, 0.26), with: .color(ink), style: scale.lineWidth(0.04))
      fill(box(0.44, 0.54, 0.12, 0.22, 0.01), rgb(0xD9A33A))
      var cup = Path()
      cup.move(to: scale.point(0.24, 0.12))
      cup.addLine(to: scale.point(0.76, 0.12))
      cup.addQuadCurve(to: scale.point(0.5, 0.62), control: scale.point(0.76, 0.58))
      cup.addQuadCurve(to: scale.point(0.24, 0.12), control: scale.point(0.24, 0.58))
      cup.closeSubpath()
      fill(cup, gold)
      fill(star(0.5, 0.33, 0.12), .white, 0)
      fill(box(0.27, 0.75, 0.46, 0.17, 0.03), darkWood)
    case .lamp:
      if time != .day {
        fill(
          polygon((0.26, 0.34), (0.74, 0.34), (0.94, 0.92), (0.06, 0.92)),
          rgb(0xFCE38A).opacity(0.25), 0)
      }
      line([(0.5, 0.36), (0.5, 0.88)], ink, 0.05)
      fill(polygon((0.35, 0.07), (0.65, 0.07), (0.78, 0.38), (0.22, 0.38)), rgb(0xFCE38A))
      fill(oval(0.5, 0.89, 0.36, 0.09), rgb(0x6B7180))
    case .chair:
      line([(0.28, 0.6), (0.28, 0.92)], ink, 0.055)
      line([(0.72, 0.6), (0.72, 0.92)], ink, 0.055)
      fill(box(0.23, 0.08, 0.54, 0.46, 0.07), rgb(0x6FA8A0))
      fill(box(0.18, 0.51, 0.64, 0.14, 0.05), rgb(0x8CC2BA))
    case .roundTable:
      line([(0.5, 0.5), (0.5, 0.88)], ink, 0.08)
      fill(oval(0.5, 0.88, 0.4, 0.1), wood)
      fill(oval(0.5, 0.46, 0.9, 0.24), rgb(0xE1B07E))
    case .starCushion:
      var cushion = Path()
      cushion.move(to: scale.point(0.12, 0.4))
      cushion.addQuadCurve(to: scale.point(0.88, 0.4), control: scale.point(0.5, 0.28))
      cushion.addQuadCurve(to: scale.point(0.88, 0.88), control: scale.point(0.97, 0.64))
      cushion.addQuadCurve(to: scale.point(0.12, 0.88), control: scale.point(0.5, 0.98))
      cushion.addQuadCurve(to: scale.point(0.12, 0.4), control: scale.point(0.03, 0.64))
      cushion.closeSubpath()
      fill(cushion, rgb(0xB58CF0))
      fill(star(0.5, 0.64, 0.17), rgb(0xFCE38A), 0)
    case .guitar:
      line([(0.58, 0.5), (0.84, 0.1)], ink, 0.11)
      line([(0.58, 0.5), (0.84, 0.1)], wood, 0.06)
      let orange = rgb(0xD8895C)
      fill(oval(0.53, 0.52, 0.34, 0.32), orange)
      fill(oval(0.38, 0.71, 0.5, 0.42), orange)
      fill(oval(0.53, 0.53, 0.28, 0.26), orange, 0)
      fill(oval(0.47, 0.61, 0.15, 0.14), darkWood)
      line([(0.29, 0.75), (0.39, 0.82)], ink, 0.04)
    case .radio:
      line([(0.3, 0.36), (0.62, 0.1)], ink, 0.03)
      fill(box(0.07, 0.36, 0.86, 0.54, 0.09), rgb(0xC8553D))
      fill(oval(0.33, 0.63, 0.34, 0.34), cream)
      fill(oval(0.33, 0.63, 0.14, 0.14), darkWood, 0)
      fill(box(0.57, 0.47, 0.28, 0.12, 0.02), rgb(0xFCE38A), 0.02)
      fill(oval(0.63, 0.75, 0.09, 0.09), cream, 0)
      fill(oval(0.79, 0.75, 0.09, 0.09), cream, 0)
    case .fishTank:
      fill(box(0.08, 0.26, 0.84, 0.64, 0.06), rgb(0xBFE6FF))
      line([(0.2, 0.84), (0.17, 0.72), (0.22, 0.6)], leaf, 0.05)
      line([(0.8, 0.84), (0.84, 0.7), (0.79, 0.56)], leaf, 0.05)
      let orange = rgb(0xF0A030)
      fill(polygon((0.58, 0.58), (0.72, 0.47), (0.72, 0.69)), orange, 0.02)
      fill(oval(0.47, 0.58, 0.3, 0.2), orange, 0.02)
      fill(oval(0.39, 0.56, 0.04, 0.04), ink, 0)
      for (x, y) in [(0.3, 0.46), (0.26, 0.36)] { fill(oval(x, y, 0.05, 0.05), .white, 0) }
    case .kadomatsu:
      for (x, top) in [(0.3, 0.26), (0.56, 0.32), (0.43, 0.08)] {
        fill(
          polygon((x, top + 0.12), (x + 0.14, top), (x + 0.14, 0.7), (x, 0.7)), rgb(0x8FC67A))
        line([(x, 0.46), (x + 0.14, 0.46)], ink, 0.02)
      }
      for (x, y) in [(0.2, 0.6), (0.8, 0.6), (0.34, 0.66), (0.66, 0.66)] {
        fill(oval(x, y, 0.24, 0.14), leaf, 0.02)
      }
      fill(box(0.24, 0.66, 0.52, 0.26, 0.03), gold)
      line([(0.25, 0.79), (0.75, 0.79)], rgb(0xC8553D), 0.05)
    case .pumpkin:
      line([(0.5, 0.28), (0.56, 0.14)], ink, 0.11)
      line([(0.5, 0.28), (0.56, 0.14)], leaf, 0.06)
      let orange = rgb(0xEE8A35)
      for x in [0.24, 0.76, 0.5] { fill(oval(x, 0.59, 0.42, 0.62), orange) }
      let glow = time == .day ? ink : rgb(0xFCE38A)
      for x in [0.34, 0.66] {
        fill(polygon((x, 0.42), (x + 0.08, 0.55), (x - 0.08, 0.55)), glow, 0)
      }
      fill(
        polygon(
          (0.28, 0.65), (0.42, 0.69), (0.5, 0.64), (0.58, 0.69), (0.72, 0.65), (0.62, 0.79),
          (0.5, 0.75), (0.38, 0.79)), glow, 0)
    case .christmasTree:
      fill(box(0.44, 0.78, 0.12, 0.14, 0.01), wood)
      for (top, bottom, half) in [(0.5, 0.82, 0.36), (0.3, 0.6, 0.29), (0.15, 0.38, 0.21)] {
        fill(polygon((0.5, top), (0.5 + half, bottom), (0.5 - half, bottom)), leaf)
      }
      let balls: [(Double, Double, UInt32)] = [
        (0.42, 0.31, 0xF07A8C), (0.6, 0.5, 0x7DB8F0), (0.36, 0.53, 0xFCE38A),
        (0.3, 0.75, 0x7DB8F0), (0.52, 0.71, 0xF07A8C), (0.72, 0.76, 0xFCE38A),
      ]
      for (x, y, color) in balls { fill(oval(x, y, 0.075, 0.075), rgb(color), 0.015) }
      fill(star(0.5, 0.15, 0.09), rgb(0xFCE38A), 0.02)
    case .window:
      fill(box(0.1, 0.08, 0.8, 0.78, 0.03), .white)
      let glass = box(0.17, 0.15, 0.66, 0.64, 0.01)
      let sky = time.sky
      fill(glass, sky.air, 0)
      var view = context
      view.clip(to: glass)
      view.fill(oval(0.65, 0.31, 0.15, 0.15), with: .color(sky.light))
      view.fill(oval(0.33, 0.84, 0.56, 0.42), with: .color(sky.hill))
      view.fill(oval(0.72, 0.86, 0.52, 0.38), with: .color(sky.hill))
      line([(0.5, 0.13), (0.5, 0.8)], .white, 0.05)
      line([(0.15, 0.47), (0.85, 0.47)], .white, 0.05)
      fill(box(0.05, 0.84, 0.9, 0.09, 0.02), rgb(0xE9DCC9))
    case .clock:
      fill(oval(0.5, 0.5, 0.84, 0.84), cream, 0.05)
      for (x, y) in [(0.5, 0.17), (0.83, 0.5), (0.5, 0.83), (0.17, 0.5)] {
        fill(oval(x, y, 0.06, 0.06), ink, 0)
      }
      line([(0.5, 0.26), (0.5, 0.5), (0.67, 0.59)], ink, 0.055)
    case .picture:
      let canvas = box(0.15, 0.23, 0.7, 0.48, 0.01)
      fill(box(0.07, 0.15, 0.86, 0.64, 0.03), rgb(0xC08A58))
      fill(canvas, rgb(0xCFE8FB), 0)
      fill(oval(0.69, 0.35, 0.12, 0.12), rgb(0xFCE38A), 0)
      fill(
        polygon(
          (0.15, 0.71), (0.15, 0.58), (0.37, 0.38), (0.54, 0.58), (0.66, 0.48),
          (0.85, 0.62), (0.85, 0.71)), rgb(0x8FB59A), 0)
    case .starMobile:
      line([(0.5, 0.05), (0.5, 0.5)], ink, 0.025)
      line([(0.14, 0.46), (0.14, 0.26), (0.5, 0.18), (0.86, 0.26), (0.86, 0.46)], ink, 0.025)
      fill(star(0.14, 0.56, 0.12), rgb(0xFCE38A), 0.02)
      fill(star(0.86, 0.56, 0.12), rgb(0xF07A8C), 0.02)
      var moon = Path()
      moon.move(to: scale.point(0.5, 0.5))
      moon.addQuadCurve(to: scale.point(0.62, 0.77), control: scale.point(0.42, 0.74))
      moon.addQuadCurve(to: scale.point(0.5, 0.5), control: scale.point(0.24, 0.78))
      moon.closeSubpath()
      fill(moon, rgb(0xB8A1F5), 0.02)
    case .windChime:
      line([(0.5, 0.06), (0.5, 0.66)], ink, 0.025)
      var bell = Path()
      bell.move(to: scale.point(0.27, 0.42))
      bell.addCurve(
        to: scale.point(0.73, 0.42), control1: scale.point(0.12, 0.02),
        control2: scale.point(0.88, 0.02))
      bell.closeSubpath()
      fill(bell, rgb(0xBFE6FF))
      fill(oval(0.42, 0.3, 0.12, 0.08), rgb(0xF07A8C), 0)
      fill(oval(0.6, 0.27, 0.1, 0.07), rgb(0xF07A8C), 0)
      fill(box(0.4, 0.62, 0.2, 0.32, 0.01), cream, 0.02)
      line([(0.5, 0.7), (0.5, 0.86)], rgb(0x7DB8F0), 0.03)
    case .creamWallpaper, .skyWallpaper, .stripedWallpaper, .nightWallpaper, .woodFloor,
      .tatamiFloor, .tileFloor, .grassFloor:
      break
    }
  }

  // MARK: - 図形

  private func oval(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Path {
    scale.ellipse(center: x, y, width: width, height: height)
  }

  private func box(
    _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double
  ) -> Path {
    Path(roundedRect: scale.rect(x, y, width, height), cornerRadius: radius * scale.side)
  }

  private func polygon(_ points: (Double, Double)...) -> Path {
    var path = Path()
    path.addLines(points.map { scale.point($0.0, $0.1) })
    path.closeSubpath()
    return path
  }

  private func star(_ x: Double, _ y: Double, _ radius: Double) -> Path {
    PetCanvasScale.star(center: scale.point(x, y), radius: radius * scale.side)
  }

  private func line(_ points: [(Double, Double)], _ color: Color, _ width: Double) {
    var path = Path()
    path.addLines(points.map { scale.point($0.0, $0.1) })
    context.stroke(path, with: .color(color), style: scale.lineWidth(width))
  }

  private func fill(_ path: Path, _ color: Color, _ width: Double = 0.03) {
    context.fill(path, with: .color(color))
    if width > 0 { context.stroke(path, with: .color(ink), style: scale.lineWidth(width)) }
  }
}

#Preview("家具") {
  LazyVGrid(columns: Array(repeating: GridItem(), count: 7)) {
    ForEach(PetFurniture.allCases, id: \.self) { PetFurnitureView(furniture: $0, size: 80) }
  }
  .padding(32)
}
