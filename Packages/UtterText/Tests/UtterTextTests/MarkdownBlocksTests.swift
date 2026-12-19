import Testing

@testable import UtterText

struct MarkdownBlocksTests {
  @Test("ただの文は段落になり、続く行は改行のまま1つの段落にまとめる")
  func plainText() {
    #expect(
      MarkdownBlocks.parse("1行目\n2行目\n\n次の段落")
        == [.paragraph("1行目\n2行目"), .paragraph("次の段落")])
    #expect(MarkdownBlocks.parse("").isEmpty)
    #expect(MarkdownBlocks.parse("  \n\n").isEmpty)
  }

  @Test("見出し・箇条書き・番号つき・引用・区切り線を分ける")
  func blocks() {
    let text = """
      # 前回のレビューで見つかった指摘
      ## 小見出し ##
      - 重大: 修正済み
        * 入れ子の項目
      1. 1つめ
      2) 2つめ
      > 引用1
      > 引用2
      ---
      おわり
      """
    #expect(
      MarkdownBlocks.parse(text) == [
        .heading(level: 1, text: "前回のレビューで見つかった指摘"),
        .heading(level: 2, text: "小見出し"),
        .bullet(depth: 0, text: "重大: 修正済み"),
        .bullet(depth: 1, text: "入れ子の項目"),
        .numbered(depth: 0, number: 1, text: "1つめ"),
        .numbered(depth: 0, number: 2, text: "2つめ"),
        .quote("引用1\n引用2"),
        .rule,
        .paragraph("おわり"),
      ])
  }

  @Test("コードの囲みの中は書き換えず、閉じていない囲みは最後までをコードにする")
  func codeFence() {
    #expect(
      MarkdownBlocks.parse("前\n```swift\n# コメント\n- x\n```\n後")
        == [.paragraph("前"), .code("# コメント\n- x"), .paragraph("後")])
    #expect(MarkdownBlocks.parse("~~~\nlet a = 1") == [.code("let a = 1")])
    #expect(MarkdownBlocks.parse("```a```") == [.paragraph("```a```")])
  }

  @Test(
    "記法に似ているが記法でない行は段落のまま",
    arguments: [
      "#タグ", "-1 度", "*強調*で始まる文", "1.5 倍", "#######7つ",
    ])
  func notMarkup(_ line: String) {
    #expect(MarkdownBlocks.parse(line) == [.paragraph(line)])
  }

  @Test("日本語の「・」の箇条書きは後ろに空白がなくても項目にする")
  func japaneseBullet() {
    #expect(
      MarkdownBlocks.parse("・一つめ\n・二つめ")
        == [.bullet(depth: 0, text: "一つめ"), .bullet(depth: 0, text: "二つめ")])
  }

  @Test("CRLF の改行も分ける")
  func crlf() {
    #expect(
      MarkdownBlocks.parse("- a\r\n- b")
        == [.bullet(depth: 0, text: "a"), .bullet(depth: 0, text: "b")])
  }
}
