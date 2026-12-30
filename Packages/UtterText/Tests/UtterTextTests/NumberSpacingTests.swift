import Testing
import UtterText

/// 日本語と数字の間の空白（TXT-02）
struct NumberSpacingTests {
  @Test(
    "TXT-02: 日本語と数字の間の空白だけを詰める",
    arguments: [
      ("会議は 4時からです。", "会議は4時からです。"),
      ("締め切りは 5月 4日に変えます。", "締め切りは5月4日に変えます。"),
      ("終わりです。 3 件あります。", "終わりです。3件あります。"),
      ("iPhone 15 を 2台", "iPhone 15を2台"),
      ("ゔ 4 ゞ", "ゔ4ゞ"),
      ("ゝ 4 ヶ所", "ゝ4ヶ所"),
      ("・ 4", "・ 4"),
      ("番号は 1 2 3", "番号は1 2 3"),
      ("Swift で書く", "Swift で書く"),
      ("一覧\n3件", "一覧\n3件"),
    ])
  func removesSpaces(input: String, expected: String) {
    #expect(NumberSpacing.removingSpaces(from: input) == expected)
  }
}
