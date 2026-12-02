import CoreGraphics
import Testing

/// メニューのパネルの高さ。中身が上限を超えてもパネルを 0 に潰さない
struct AppMenuLayoutTests {
  @Test("中身が画面に収まるときは中身の高さで開く")
  func fitsScreen() {
    #expect(AppMenuLayout.panelHeight(contentHeight: 520, screenVisibleHeight: 1000) == 520)
  }

  @Test("中身が画面を超えるときは画面に収まる最大の高さで開き、残りはスクロールする")
  func exceedsScreen() {
    #expect(
      AppMenuLayout.panelHeight(contentHeight: 900, screenVisibleHeight: 700)
        == 700 - AppMenuLayout.screenMargin)
  }

  @Test("600pt を超える中身でも、画面が大きければ全部を出す（以前は 600pt を超えると潰れた）")
  func tallerThanOldCap() {
    #expect(AppMenuLayout.panelHeight(contentHeight: 760, screenVisibleHeight: 1100) == 760)
  }

  @Test("中身をまだ測っていないときや 0 のときは、画面に収まる最大の高さで開く")
  func notMeasured() {
    let limit: CGFloat = 900 - AppMenuLayout.screenMargin
    #expect(AppMenuLayout.panelHeight(contentHeight: nil, screenVisibleHeight: 900) == limit)
    #expect(AppMenuLayout.panelHeight(contentHeight: 0, screenVisibleHeight: 900) == limit)
  }

  @Test("画面の大きさが分からないときは決まった上限、とても小さい画面でも最小の高さは保つ")
  func unknownOrTinyScreen() {
    #expect(
      AppMenuLayout.panelHeight(contentHeight: 800, screenVisibleHeight: nil)
        == AppMenuLayout.fallbackMaxHeight)
    #expect(
      AppMenuLayout.panelHeight(contentHeight: 800, screenVisibleHeight: 100)
        == AppMenuLayout.minimumHeight)
  }
}
