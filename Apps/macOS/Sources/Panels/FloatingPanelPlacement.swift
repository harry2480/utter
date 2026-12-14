import CoreGraphics

/// 操作できるパネルを置く位置の計算（#438）。座標は AppKit の画面座標（左下が原点、上が y の正）。
///
/// - 選択範囲の位置（`anchor`）が分かれば、その下に置き、下に入らなければ上に置く。左端は選択範囲にそろえる
/// - 分からない（Electron などで読めない）ときは、選択範囲のある画面が分からないため `fallbackScreen` の上中央に置く
/// - どちらも画面（Dock・メニューバーを除いた範囲）の外にはみ出さないよう収める
enum FloatingPanelPlacement {
  /// 選択範囲とパネルの間
  static let gap: CGFloat = 8
  /// 上中央に置くときの、画面の上端からの割合
  static let topInsetRatio: CGFloat = 0.12

  /// - Parameters:
  ///   - size: パネルの大きさ
  ///   - anchor: 選択範囲の位置。分からなければ `nil`
  ///   - screens: 各画面の Dock・メニューバーを除いた範囲（`NSScreen.visibleFrame`）
  ///   - fallbackScreen: 選択範囲が分からない・どの画面にもないときに使う画面の範囲（マウスのある画面など）
  static func frame(
    size: CGSize, anchor: CGRect?, screens: [CGRect], fallbackScreen: CGRect
  ) -> CGRect {
    guard let anchor, let screen = screen(containing: anchor, in: screens) else {
      let origin = CGPoint(
        x: fallbackScreen.midX - size.width / 2,
        y: fallbackScreen.maxY - fallbackScreen.height * topInsetRatio - size.height)
      return clamp(CGRect(origin: origin, size: size), into: fallbackScreen)
    }
    var origin = CGPoint(x: anchor.minX, y: anchor.minY - gap - size.height)
    if origin.y < screen.minY {
      let above = anchor.maxY + gap
      if above + size.height <= screen.maxY {
        origin.y = above
      }
    }
    return clamp(CGRect(origin: origin, size: size), into: screen)
  }

  /// 画面の中央に置くウィンドウの位置と大きさ（翻訳ウィンドウ, TRN-14）。画面より大きければ画面の大きさまで縮める
  static func centered(size: CGSize, in screen: CGRect) -> CGRect {
    let fitted = CGSize(
      width: min(size.width, screen.width), height: min(size.height, screen.height))
    return CGRect(
      x: screen.midX - fitted.width / 2, y: screen.midY - fitted.height / 2,
      width: fitted.width, height: fitted.height)
  }

  /// 選択範囲と重なりのいちばん大きい画面。どの画面とも重ならなければ `nil`
  static func screen(containing anchor: CGRect, in screens: [CGRect]) -> CGRect? {
    // 幅か高さが 0 の範囲（挿入位置）は重なりの面積が 0 になるため、少し広げて比べる
    let probe = anchor.insetBy(dx: -0.5, dy: -0.5)
    return
      screens
      .map { ($0, $0.intersection(probe)) }
      .filter { !$0.1.isNull && !$0.1.isEmpty }
      .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?
      .0
  }

  /// 画面の中に収める。画面より大きければ、左上をそろえる
  static func clamp(_ frame: CGRect, into screen: CGRect) -> CGRect {
    var result = frame
    result.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
    result.origin.y = max(min(frame.minY, screen.maxY - frame.height), screen.minY)
    if frame.height > screen.height { result.origin.y = screen.maxY - frame.height }
    return result
  }

  /// Accessibility の画面座標（主画面の左上が原点、下が y の正）を AppKit の画面座標に直す
  /// - Parameter primaryScreenHeight: 主画面（メニューバーのある画面, `NSScreen.screens.first`）の高さ
  static func appKitRect(fromAccessibility rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
    CGRect(
      x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
  }
}
