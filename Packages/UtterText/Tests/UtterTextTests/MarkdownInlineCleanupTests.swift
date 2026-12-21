import Testing

@testable import UtterText

struct MarkdownInlineCleanupTests {
  @Test("画像は読み込まずに説明だけを出す。説明がなければ「画像」とだけ出す")
  func images() {
    #expect(
      MarkdownInlineCleanup.simplify("図 ![構成図](https://example.com/a.png) を見る") == "図 ［画像: 構成図］ を見る"
    )
    #expect(MarkdownInlineCleanup.simplify("![](a.png)") == "［画像］")
    #expect(MarkdownInlineCleanup.simplify("![logo](https://e.com/a_(b).png)") == "［画像: logo］")
    #expect(MarkdownInlineCleanup.simplify(#"<img src="a.png" alt="ロゴ">"#) == "［画像: ロゴ］")
  }

  @Test("脚注の参照は [1] にする")
  func footnoteReferences() {
    #expect(MarkdownInlineCleanup.simplify("本文[^1]と[^note]") == "本文[1]と[note]")
  }

  @Test("書式のタグは Markdown に直し、ほかの知っているタグは外し、文字の参照を戻す")
  func htmlTags() {
    #expect(
      MarkdownInlineCleanup.simplify("<b>太字</b>と<em>斜体</em>と<kbd>Cmd</kbd><br>次の行")
        == "**太字**と*斜体*と`Cmd`\n次の行")
    #expect(
      MarkdownInlineCleanup.simplify(#"<span class="x">文</span><sup>2</sup> &amp; &lt;"#)
        == "文2 & <")
    #expect(
      MarkdownInlineCleanup.simplify(#"<a href="https://example.com"><b>リンク</b></a>"#) == "**リンク**")
  }

  @Test("知らない <…>・行の中のコードの中は変えない")
  func keepsUnknownAndCode() {
    #expect(MarkdownInlineCleanup.simplify("Array<String> と a < b") == "Array<String> と a < b")
    #expect(MarkdownInlineCleanup.simplify("`<br>` と `![x](y)`") == "`<br>` と `![x](y)`")
    #expect(MarkdownInlineCleanup.simplify("ふつうの文") == "ふつうの文")
    // 1つだけのタグ・型の書き方・閉じのないタグは、話題として書かれたものとして残す
    #expect(MarkdownInlineCleanup.simplify("Use <div> for layout") == "Use <div> for layout")
    #expect(
      MarkdownInlineCleanup.simplify("Use the <b> tag and <i> tag") == "Use the <b> tag and <i> tag"
    )
    #expect(MarkdownInlineCleanup.simplify("List<I> and Box<U>") == "List<I> and Box<U>")
    #expect(MarkdownInlineCleanup.simplify("x <a and y> z") == "x <a and y> z")
    #expect(MarkdownInlineCleanup.simplify("<code>a</code> and <code>") == "`a` and <code>")
    #expect(MarkdownInlineCleanup.simplify("&lt;b&gt;x&lt;/b&gt;") == "<b>x</b>")
  }

  @Test("タグだけの行と区切り線のタグを見分ける")
  func tagOnlyLines() {
    #expect(MarkdownInlineCleanup.isTagOnlyLine("<details>"))
    #expect(MarkdownInlineCleanup.isTagOnlyLine(#"<p align="center"></p>"#))
    #expect(!MarkdownInlineCleanup.isTagOnlyLine("<summary>補足</summary>"))
    #expect(!MarkdownInlineCleanup.isTagOnlyLine("<String>"))
    #expect(MarkdownInlineCleanup.isHorizontalRuleTag("<hr/>"))
    #expect(!MarkdownInlineCleanup.isTagOnlyLine("<hr>"))
  }
}
