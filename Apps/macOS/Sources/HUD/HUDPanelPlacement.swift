import CoreGraphics
import UtterCore

/// HUD のパネルを置く枠の計算（REC-03）。`HUDPanel` が使い、画面を持たずにテストできるよう分ける
enum HUDPanelPlacement {
  /// 画面の端（メニューバーと Dock を除いた範囲）からの間隔（仮置き）
  static let edgeMargin: CGFloat = 48
  /// 上に置くときの、メニューバー（ノッチ）の下からの間隔（仮置き。メニューバーに寄せすぎない程度）
  static let topMargin: CGFloat = 12
  /// 右下の隅に置くときの、画面の右端からの間隔（仮置き）
  static let trailingMargin: CGFloat = 20
  /// 右下の隅に置くとき、画面の隅のペットの上へずらす場合の、ペットの上端からの間隔（仮置き）
  static let petSpacing: CGFloat = 8

  /// HUD を置ける範囲。`visibleFrame`（メニューバーと Dock を除いた範囲）の上端を、メニューバーとノッチ（`safeAreaTop`）の
  /// 下までに下げる。メニューバーを自動で隠す設定では `visibleFrame` の上端が画面の上端（`screenFrame.maxY`）と同じになり、
  /// ノッチのある画面では上に置いた HUD がノッチに隠れるため
  static func area(screenFrame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat) -> CGRect {
    let topInset = max(safeAreaTop, screenFrame.maxY - visibleFrame.maxY, 0)
    var area = visibleFrame
    area.size.height = max(screenFrame.maxY - topInset - visibleFrame.minY, 0)
    return area
  }

  /// 表示を始めるときの枠。`area` は HUD を置ける範囲（`area(screenFrame:visibleFrame:safeAreaTop:)`）。
  ///
  /// 右下の隅に置くとき、HUD（影の余白 `inset` を除いた中身）が `cornerPet`（画面の隅に出ているペットの枠）と重なるなら、
  /// ペットの上端から `petSpacing` 空けた高さまで上へずらす。ほかの場所ではペットを避けない
  static func initialFrame(
    size: CGSize, in area: CGRect, placement: HUDPlacement, inset: CGFloat,
    cornerPet: CGRect? = nil
  ) -> CGRect {
    let x: CGFloat
    var y: CGFloat
    switch placement {
    case .top:
      x = area.midX - size.width / 2
      y = area.maxY - topMargin - size.height + inset
    case .bottom:
      x = area.midX - size.width / 2
      y = area.minY + edgeMargin - inset
    case .bottomTrailing:
      x = area.maxX - trailingMargin - size.width + inset
      y = area.minY + edgeMargin - inset
      let content = CGRect(x: x, y: y, width: size.width, height: size.height)
        .insetBy(dx: inset, dy: inset)
      if let cornerPet, content.intersects(cornerPet) {
        y = cornerPet.maxY + petSpacing - inset
      }
    }
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }

  /// 表示中に内容を更新したときの枠。`area` は今載っている画面の HUD を置ける範囲（分からなければ `nil`）。
  ///
  /// 画面が分かるときは、どの場所でも今の大きさで画面の端から置き直す（表示を始めたときと同じ位置になる）。
  /// 今の枠を基準に置き直すと、AppKit が中身の大きさに合わせてウインドウを直す動き（上端を保つ）と交互になり、
  /// 端数の分だけ少しずつ上へずれていくため（録音中に HUD が上がっていく）。
  /// 右下の隅は、ペットの枠（`cornerPet`）も見て置き直す。HUD が上へ伸びてペットと重なるとき・表示中にペットを
  /// 動かしたときにも避け、ペットが離れたら元の高さ（Dock の上）へ戻す。画面が分からないときは大きさだけ変える
  static func updatedFrame(
    _ frame: CGRect, to size: CGSize, in area: CGRect?, placement: HUDPlacement, inset: CGFloat,
    cornerPet: CGRect?
  ) -> CGRect {
    guard let area else {
      return resizedFrame(frame, to: size, placement: placement)
    }
    return initialFrame(
      size: size, in: area, placement: placement, inset: inset, cornerPet: cornerPet)
  }

  /// 中身の大きさを、ウインドウの枠に使う大きさにする。端数があると、AppKit が丸めた枠と計算した枠が食い違い、
  /// 内容の更新のたびに置き直し続けるため、整数に切り上げる（`PetSize.footprint` と同じ）
  static func panelSize(fitting size: CGSize) -> CGSize {
    CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
  }

  /// 画面が分からないときに、表示中に大きさが変わったときの枠。横は中央（右下の隅なら右端）を、縦は伸びる側の反対の端を保つ
  static func resizedFrame(_ frame: CGRect, to size: CGSize, placement: HUDPlacement) -> CGRect {
    let x =
      placement == .bottomTrailing ? frame.maxX - size.width : frame.midX - size.width / 2
    let y = placement == .top ? frame.maxY - size.height : frame.minY
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }
}
