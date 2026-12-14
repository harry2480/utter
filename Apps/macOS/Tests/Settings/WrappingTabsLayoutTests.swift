import CoreGraphics
import Testing

@Suite("設定のタブの折り返し")
struct WrappingTabsLayoutTests {
  private let tab = CGSize(width: 100, height: 32)

  @Test("幅に収まれば1行に並べる")
  func singleRow() {
    let rows = WrappingTabsLayout.rows(
      for: Array(repeating: tab, count: 3), maxWidth: 320, spacing: 4)
    #expect(rows.map(\.indices) == [[0, 1, 2]])
    #expect(rows[0].width == 308)
  }

  @Test("幅を超えるタブは次の行へ折り返し、行の上端は前の行の高さと間隔の分だけ下がる")
  func wrapsToNextRow() {
    let rows = WrappingTabsLayout.rows(
      for: Array(repeating: tab, count: 7), maxWidth: 310, spacing: 4)
    #expect(rows.map(\.indices) == [[0, 1, 2], [3, 4, 5], [6]])
    #expect(rows.map(\.y) == [0, 36, 72])
  }

  @Test("1つで幅を超えるタブは、その行に1つだけ置く")
  func oversizedTabTakesOwnRow() {
    let wide = CGSize(width: 500, height: 32)
    let rows = WrappingTabsLayout.rows(for: [tab, wide, tab], maxWidth: 300, spacing: 4)
    #expect(rows.map(\.indices) == [[0], [1], [2]])
  }

  @Test("幅の制約がなければ1行に並べ、行の高さは一番高いタブに合わせる")
  func unconstrainedWidth() {
    let tall = CGSize(width: 80, height: 40)
    let rows = WrappingTabsLayout.rows(for: [tab, tall, tab], maxWidth: nil, spacing: 4)
    #expect(rows.map(\.indices) == [[0, 1, 2]])
    #expect(rows[0].height == 40)
  }
}
