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

  @Test("箇条書きの項目の続きの行は項目につなぐ。空行の後は字下げした行だけつなぎ、字下げのない行は段落にする")
  func listContinuation() {
    let text = """
      - 1つめの項目
        続きの行
      すぐ後の字下げのない行
      2. 番号の項目

         空行の後の字下げした段落
      - 次の項目

      ふつうの段落
      """
    #expect(
      MarkdownBlocks.parse(text) == [
        .bullet(depth: 0, text: "1つめの項目\n続きの行\nすぐ後の字下げのない行"),
        .numbered(depth: 0, number: 2, text: "番号の項目\n\n空行の後の字下げした段落"),
        .bullet(depth: 0, text: "次の項目"),
        .paragraph("ふつうの段落"),
      ])
  }

  @Test("引用の中は > を除いた Markdown のまま持ち、分け直すと箇条書きになる")
  func quoteWithList() {
    let blocks = MarkdownBlocks.parse("> 前置き\n> - 項目1\n> - 項目2")
    #expect(blocks == [.quote("前置き\n- 項目1\n- 項目2")])
    // 引用の中の字下げは残し、入れ子の箇条書きの深さを保つ
    #expect(MarkdownBlocks.parse("> - a\n>   - b") == [.quote("- a\n  - b")])
    #expect(
      MarkdownBlocks.parse("- a\n  - b")
        == [.bullet(depth: 0, text: "a"), .bullet(depth: 1, text: "b")])
    #expect(
      MarkdownBlocks.parse("前置き\n- 項目1\n- 項目2")
        == [.paragraph("前置き"), .bullet(depth: 0, text: "項目1"), .bullet(depth: 0, text: "項目2")])
  }

  @Test("脚注の定義を分ける。HTML のタグだけの行は空行にし、<hr> は区切り線にする")
  func footnotesAndTags() {
    let text = """
      本文[^1]
      <details>
      <summary>補足</summary>
      </details>
      <hr>
      [^1]: 脚注の本文
      """
    #expect(
      MarkdownBlocks.parse(text) == [
        .paragraph("本文[^1]"),
        .paragraph("<summary>補足</summary>"),
        .rule,
        .footnote(label: "1", text: "脚注の本文"),
      ])
  }

  @Test("箇条書きのすぐ後の表の後ろの行は、表より前の項目につなげない")
  func tableAfterListItem() {
    let table = MarkdownTable(
      header: ["a", "b"], alignments: [.leading, .leading], rows: [["1", "2"]])
    #expect(
      MarkdownBlocks.parse("- 項目\n| a | b |\n|---|---|\n| 1 | 2 |\n次の段落")
        == [.bullet(depth: 0, text: "項目"), .table(table), .paragraph("次の段落")])
    #expect(
      MarkdownBlocks.parse("- 項目\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |\n\n  字下げの続き")
        == [.bullet(depth: 0, text: "項目"), .table(table), .paragraph("字下げの続き")])
  }
}
