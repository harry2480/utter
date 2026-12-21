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

  @Test("書式のタグは Markdown に直し、ほかの知っているタグは外す。文字の参照は表示の解析に任せて戻さない")
  func htmlTags() {
    #expect(
      MarkdownInlineCleanup.simplify("<b>太字</b>と<em>斜体</em>と<kbd>Cmd</kbd><br>次の行")
        == "**太字**と*斜体*と`Cmd`\n次の行")
    #expect(
      MarkdownInlineCleanup.simplify(#"<span class="x">文</span><sup>2</sup> &amp; &lt;"#)
        == "文2 &amp; &lt;")
    #expect(
      MarkdownInlineCleanup.simplify(#"<a href="https://example.com"><b>リンク</b></a>"#) == "**リンク**")
    // README によくある1行の <details>・見出し・項目のタグ
    #expect(MarkdownInlineCleanup.simplify("<details><summary>補足</summary>") == "補足")
    #expect(MarkdownInlineCleanup.simplify(#"<h1 align="center">題名</h1>"#) == "**題名**")
    #expect(MarkdownInlineCleanup.simplify("<ul><li>項目</li></ul>") == "項目")
    // <br> を挟んだ太字・中身の前後に空白がある太字
    #expect(MarkdownInlineCleanup.simplify("<b>x<br>y</b>") == "**x\ny**")
    #expect(MarkdownInlineCleanup.simplify("<b> 注意 </b>") == " **注意** ")
    // 正規表現の書き方は脚注の参照とみなさない
    #expect(MarkdownInlineCleanup.simplify("正規表現 [^0-9] は") == "正規表現 [^0-9] は")
    // コードをまたぐタグの組も直す。コードの前で切れた所を行の末尾とみなさない
    #expect(MarkdownInlineCleanup.simplify("<b>run `cmd` now</b>") == "**run `cmd` now**")
    #expect(
      MarkdownInlineCleanup.simplify("Use <div> `x` for layout") == "Use <div> `x` for layout")
    // alt は単一引用符・引用符なしも受ける
    #expect(MarkdownInlineCleanup.simplify("<img src='a.png' alt='説明'>") == "［画像: 説明］")
    #expect(MarkdownInlineCleanup.simplify("<img alt=図1 src=a.png>") == "［画像: 図1］")
    // 英数字でない脚注の名前も参照として直す
    #expect(MarkdownInlineCleanup.simplify("本文[^注]") == "本文[注]")
    // 中身の前後のタブも記号の外に出す。中身に「`」があるコードは長い区切りで囲む
    #expect(MarkdownInlineCleanup.simplify("<b>\tx\t</b>") == "\t**x**\t")
    #expect(MarkdownInlineCleanup.simplify("<code>a`b</code>") == "`` a`b ``")
    // コードの中に目印と同じ文字があっても、展開し直さずそのまま戻す
    let marked = "`\u{E000}0\u{E001}` と `\u{E000}1\u{E001}` <b>x</b>"
    #expect(
      MarkdownInlineCleanup.simplify(marked) == "`\u{E000}0\u{E001}` と `\u{E000}1\u{E001}` **x**")
    // タグだけの行の判定は、小文字のタグだけ
    #expect(!MarkdownInlineCleanup.isTagOnlyLine("<P>"))
    #expect(MarkdownInlineCleanup.isTagOnlyLine("<p>"))
  }

  @Test("知らない <…>・行の中のコードの中は変えない")
  func keepsUnknownAndCode() {
    #expect(MarkdownInlineCleanup.simplify("Array<String> と a < b") == "Array<String> と a < b")
    #expect(MarkdownInlineCleanup.simplify("`<br>` と `![x](y)`") == "`<br>` と `![x](y)`")
    // 2つ以上の「`」で囲んだコードの中も変えない。閉じのない「`」はただの文字
    #expect(MarkdownInlineCleanup.simplify("``<br> ![x](y) &amp;``") == "``<br> ![x](y) &amp;``")
    #expect(MarkdownInlineCleanup.simplify("``a`b <br>``") == "``a`b <br>``")
    #expect(MarkdownInlineCleanup.simplify("` と &amp;") == "` と &amp;")
    #expect(MarkdownInlineCleanup.simplify("ふつうの文") == "ふつうの文")
    // 1つだけのタグ・型の書き方・閉じのないタグは、話題として書かれたものとして残す
    #expect(MarkdownInlineCleanup.simplify("Use <div> for layout") == "Use <div> for layout")
    #expect(
      MarkdownInlineCleanup.simplify("Use the <b> tag and <i> tag") == "Use the <b> tag and <i> tag"
    )
    #expect(MarkdownInlineCleanup.simplify("List<I> and Box<U>") == "List<I> and Box<U>")
    #expect(MarkdownInlineCleanup.simplify("x <a and y> z") == "x <a and y> z")
    #expect(MarkdownInlineCleanup.simplify("<code>a</code> and <code>") == "`a` and <code>")
    // 文字の参照は、表示の Markdown の解析が戻すため、ここでは戻さない（`&amp;lt;` を `<` にしない）
    #expect(MarkdownInlineCleanup.simplify("&lt;b&gt;x&lt;/b&gt;") == "&lt;b&gt;x&lt;/b&gt;")
    #expect(MarkdownInlineCleanup.simplify("&amp;lt; は < のエスケープ") == "&amp;lt; は < のエスケープ")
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
