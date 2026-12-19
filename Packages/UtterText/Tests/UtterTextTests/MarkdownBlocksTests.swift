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

  @Test("表は見出しの行・区切りの行・本文の行を分け、列の寄せを読む。前後の段落とは分ける")
  func table() {
    let text = """
      前の段落
      | 名前 | 説明 | 数 |
      |:---|:---:|---:|
      | `a\\|b` | **太字** | 1 |
      | 足りない |
      後の段落
      """
    #expect(
      MarkdownBlocks.parse(text) == [
        .paragraph("前の段落"),
        .table(
          MarkdownTable(
            header: ["名前", "説明", "数"], alignments: [.leading, .center, .trailing],
            rows: [["`a|b`", "**太字**", "1"], ["足りない", "", ""]])),
        .paragraph("後の段落"),
      ])
  }

  @Test("表: セルの中の行内コードの | では分けない。\\| は | にする。最後の | がなくても読む")
  func tableCells() {
    #expect(MarkdownBlocks.tableCells("| `x | y` | z |") == ["`x | y`", "z"])
    #expect(MarkdownBlocks.tableCells("| a \\| b | c") == ["a | b", "c"])
    #expect(MarkdownBlocks.tableCells("a | b") == ["a", "b"])
    #expect(MarkdownBlocks.tableCells("a b") == nil)
    #expect(MarkdownBlocks.tableCells("`a | b`") == nil)
    // 2個の「`」で囲んだコードの中の | でも分けない
    #expect(MarkdownBlocks.tableCells("| ``x | y`` | z |") == ["``x | y``", "z"])
    // 閉じない「`」はただの文字として扱い、後ろの | で分ける
    #expect(MarkdownBlocks.tableCells("| it`s | b |") == ["it`s", "b"])
  }

  @Test("表: 区切りの行がまだ届いていない・列の数が合わないときは表にしない")
  func incompleteTable() {
    #expect(MarkdownBlocks.parse("| a | b |") == [.paragraph("| a | b |")])
    #expect(
      MarkdownBlocks.parse("| a | b |\n|---|") == [.paragraph("| a | b |\n|---|")])
    #expect(
      MarkdownBlocks.parse("| a | b |\n|---|---|")
        == [.table(MarkdownTable(header: ["a", "b"], alignments: [.leading, .leading], rows: []))])
  }

  @Test("表: コードの囲みの中の | の行は表にしない")
  func tableInsideCode() {
    #expect(
      MarkdownBlocks.parse("```\n| a | b |\n|---|---|\n```") == [.code("| a | b |\n|---|---|")])
  }

  @Test("表: 先頭の | がない表も表にする")
  func tableWithoutLeadingPipe() {
    #expect(
      MarkdownBlocks.parse("A | B\n--- | ---:\nx | y")
        == [
          .table(
            MarkdownTable(
              header: ["A", "B"], alignments: [.leading, .trailing], rows: [["x", "y"]]))
        ])
  }

  @Test("表: 区切りの行は、先頭の :・続く -・末尾の : の順のときだけ区切りとみなす")
  func tableAlignmentOrder() {
    #expect(
      MarkdownBlocks.tableAlignments("| :---: | --- | ---: |") == [.center, .leading, .trailing])
    #expect(MarkdownBlocks.tableAlignments("|-:-|---|") == nil)
    #expect(MarkdownBlocks.tableAlignments("| -- -- | --- |") == nil)
    #expect(MarkdownBlocks.tableAlignments("| ::- | --- |") == nil)
    #expect(MarkdownBlocks.tableAlignments("| : | --- |") == nil)
  }

  @Test("表: 先頭の | がない見出し・コードの囲みは表にせず、表の本文もその行で終える")
  func otherBlocksWinOverTable() {
    #expect(MarkdownBlocks.parse("# 次 | 説明\n--- | ---").first == .heading(level: 1, text: "次 | 説明"))
    #expect(MarkdownBlocks.parse("~~~ | shell\n--- | ---") == [.code("--- | ---")])
    #expect(
      MarkdownBlocks.parse("A | B\n--- | ---\nx | y\n# 次 | 説明")
        == [
          .table(
            MarkdownTable(
              header: ["A", "B"], alignments: [.leading, .leading], rows: [["x", "y"]])),
          .heading(level: 1, text: "次 | 説明"),
        ])
  }
}
