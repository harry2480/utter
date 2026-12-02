import CoreGraphics

/// メニューのパネルの高さ
enum AppMenuLayout {
  /// 画面の上下に残す余白（メニューバーの下から画面の下端まで、パネルが張り付かないように）
  static let screenMargin: CGFloat = 40
  /// 画面の大きさが分からないときの上限
  static let fallbackMaxHeight: CGFloat = 600
  /// パネルの最小の高さ（画面がとても小さくても、状態と最初の操作は見えるように）
  static let minimumHeight: CGFloat = 200

  /// 中身が画面に収まるときは中身の高さ、収まらないときは画面に収まる最大の高さ（残りはスクロール）。
  /// 中身をまだ測っていないときは、画面に収まる最大の高さで開く（0 に潰さない）
  static func panelHeight(contentHeight: CGFloat?, screenVisibleHeight: CGFloat?) -> CGFloat {
    let limit = max(
      minimumHeight,
      screenVisibleHeight.map { $0 - screenMargin } ?? fallbackMaxHeight)
    guard let contentHeight, contentHeight > 0 else { return limit }
    return min(contentHeight, limit)
  }
}
