import CoreGraphics
import UtterCore

/// 入力欄の選択範囲の画面上の位置を読む口（#438）。翻訳・気軽に聞くのパネルを選択の近くに出すために使う。
///
/// Accessibility の範囲の境界（`AXBoundsForRange`）で読み、追加の権限は要らない。読めないアプリ（Electron など）・
/// 位置が分からない（大きさが 0 で位置もない）ときは `nil`。値は Accessibility の画面座標（主画面の左上が原点）で返し、
/// AppKit の画面座標へは `FloatingPanelPlacement.appKitRect(fromAccessibility:primaryScreenHeight:)` で直す
@MainActor
protocol SelectionBoundsReading: AnyObject {
  func selectionBounds(of target: InsertionTargetID) -> CGRect?
}

enum SelectionBounds {
  /// 使える範囲か。幅も高さも 0 で原点にある・数でない値は、アプリが位置を返さなかったとみなす
  static func accessibilityRect(_ rect: CGRect) -> CGRect? {
    guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite,
      rect.height.isFinite, rect.width >= 0, rect.height >= 0
    else { return nil }
    if rect.width == 0, rect.height == 0, rect.origin == .zero { return nil }
    return rect
  }
}
