import SwiftUI
import UtterCore

/// たまごの絵（PET-07）。ペットと同じく画像を使わず図形で描く。名前は横に文で出すため、読み上げからは外す
struct PetEggView: View {
  let kind: PetEggKind
  let size: Double

  var body: some View {
    Canvas { context, canvasSize in
      kind.draw(in: context, scale: PetCanvasScale(side: min(canvasSize.width, canvasSize.height)))
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

extension PetEggKind {
  /// 画面に出す名前
  var displayName: String {
    switch self {
    case .forest: "森のたまご"
    case .sky: "空のたまご"
    case .celebration: "お祝いのたまご"
    case .word: "ことばのたまご"
    }
  }

  fileprivate func draw(in context: GraphicsContext, scale: PetCanvasScale) {
    let ink = UtterTheme.petInk
    var shell = Path()
    shell.move(to: scale.point(0.5, 0.06))
    shell.addCurve(
      to: scale.point(0.5, 0.94), control1: scale.point(0.86, 0.06),
      control2: scale.point(1.02, 0.94))
    shell.addCurve(
      to: scale.point(0.5, 0.06), control1: scale.point(-0.02, 0.94),
      control2: scale.point(0.14, 0.06))
    shell.closeSubpath()
    context.fill(shell, with: .color(colors.shell))

    // 模様は殻の内側だけに描く
    var inside = context
    inside.clip(to: shell)
    for (x, y, size) in [(0.36, 0.36, 0.14), (0.64, 0.54, 0.18), (0.34, 0.74, 0.16)] {
      inside.fill(
        scale.ellipse(center: x, y, width: size, height: size), with: .color(colors.pattern))
    }
    context.stroke(shell, with: .color(ink), style: scale.lineWidth(0.04))
  }

  private var colors: (shell: Color, pattern: Color) {
    switch self {
    case .forest: (UtterTheme.eggForest, UtterTheme.eggForestPattern)
    case .sky: (UtterTheme.eggSky, UtterTheme.eggSkyPattern)
    case .celebration: (UtterTheme.eggCelebration, UtterTheme.eggCelebrationPattern)
    case .word: (UtterTheme.eggWord, UtterTheme.eggWordPattern)
    }
  }
}

#Preview("たまご") {
  HStack {
    ForEach(PetEggKind.allCases, id: \.self) { PetEggView(kind: $0, size: 64) }
  }
  .padding()
}
