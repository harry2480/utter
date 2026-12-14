import SwiftUI

/// 設定のタブを左から並べ、幅に収まらなければ次の行へ折り返す（横にスクロールさせない）。
///
/// 各タブは自分の大きさ（`fixedSize`）で置き、名前を省略しない。行の高さはその行で一番高いタブに合わせる
struct WrappingTabsLayout: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = Self.rows(
      for: subviews.map { $0.sizeThatFits(.unspecified) }, maxWidth: proposal.width,
      spacing: spacing)
    return CGSize(
      width: proposal.width ?? rows.map(\.width).max() ?? 0,
      height: rows.last.map { $0.y + $0.height } ?? 0)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    for row in Self.rows(for: sizes, maxWidth: bounds.width, spacing: spacing) {
      var x = bounds.minX
      for index in row.indices {
        subviews[index].place(
          at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(sizes[index]))
        x += sizes[index].width + spacing
      }
    }
  }

  /// 折り返した行。`indices` はその行に置くタブの番号、`y` は行の上端、`width` は行の幅
  struct Row: Equatable {
    var indices: [Int]
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
  }

  /// 大きさの並びを、`maxWidth` に収まるように行へ分ける。1つで幅を超えるタブは、その行に1つだけ置く。
  /// `maxWidth` が `nil`（幅の制約なし）なら1行に並べる
  static func rows(for sizes: [CGSize], maxWidth: CGFloat?, spacing: CGFloat) -> [Row] {
    var rows: [Row] = []
    var current = Row(indices: [], y: 0, width: 0, height: 0)
    for (index, size) in sizes.enumerated() {
      let added = current.indices.isEmpty ? size.width : current.width + spacing + size.width
      if let maxWidth, !current.indices.isEmpty, added > maxWidth {
        rows.append(current)
        current = Row(indices: [], y: current.y + current.height + spacing, width: 0, height: 0)
      }
      current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
      current.height = max(current.height, size.height)
      current.indices.append(index)
    }
    if !current.indices.isEmpty { rows.append(current) }
    return rows
  }
}
