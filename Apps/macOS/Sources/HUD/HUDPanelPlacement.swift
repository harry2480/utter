import CoreGraphics
import UtterCore

/// HUD のパネルを置く枠の計算（REC-03）。`HUDPanel` が使い、画面を持たずにテストできるよう分ける
enum HUDPanelPlacement {
  /// 画面の端（メニューバーと Dock を除いた範囲）からの間隔（仮置き）
  static let edgeMargin: CGFloat = 48
  /// 上に置くときの、メニューバーの下からの間隔（仮置き。メニューバーに寄せすぎない程度）
  static let topMargin: CGFloat = 12
  /// 右下の隅に置くときの、画面の右端からの間隔（仮置き）
  static let trailingMargin: CGFloat = 20

  /// 表示を始めるときの枠。`visibleFrame` はメニューバーと Dock を除いた画面の範囲
  static func initialFrame(
    size: CGSize, in visibleFrame: CGRect, placement: HUDPlacement, inset: CGFloat
  ) -> CGRect {
    let x: CGFloat
    let y: CGFloat
    switch placement {
    case .top:
      x = visibleFrame.midX - size.width / 2
      y = visibleFrame.maxY - topMargin - size.height + inset
    case .bottom:
      x = visibleFrame.midX - size.width / 2
      y = visibleFrame.minY + edgeMargin - inset
    case .bottomTrailing:
      x = visibleFrame.maxX - trailingMargin - size.width + inset
      y = visibleFrame.minY + edgeMargin - inset
    }
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }

  /// 表示中に大きさが変わったときの枠。横は中央（右下の隅なら右端）を、縦は伸びる側の反対の端を保つ
  static func resizedFrame(_ frame: CGRect, to size: CGSize, placement: HUDPlacement) -> CGRect {
    let x =
      placement == .bottomTrailing ? frame.maxX - size.width : frame.midX - size.width / 2
    let y = placement == .top ? frame.maxY - size.height : frame.minY
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }
}
