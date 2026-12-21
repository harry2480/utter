import Foundation
import SwiftUI
import Testing
import UtterText

struct TranslationMarkdownDisplayTests {
  @Test("解説の行頭の箇条書きの記号は除き、行の中の太字の記号は残す")
  func noteLines() {
    let note = "- 「major」を「重大」とした\n・用語を補った\n**太字**で始まる行\n*  \n-1 度の差"
    #expect(
      TranslationNoteLines.split(note) == [
        "「major」を「重大」とした", "用語を補った", "**太字**で始まる行", "-1 度の差",
      ])
  }

  @Test("行の中の太字・コードを解き、記号は表示に残さない")
  func inlineMarkup() {
    let text = MarkdownInline.attributed("**重大** な `Source` の件")
    #expect(String(text.characters) == "重大 な Source の件")
  }

  @Test("訳案のリンクは押せる形にせず、文字の後ろに行き先を添える。文字が行き先と同じなら添えない")
  func linksShowDestination() {
    let text = MarkdownInline.styled(
      "[公式サイト](https://example.com/a) と [https://example.com](https://example.com)")
    #expect(String(text.characters) == "公式サイト（https://example.com/a） と https://example.com")
    #expect(text.runs.allSatisfy { $0.link == nil })
    // リンクの中に強調があって run が分かれても、行き先は1回だけ添える
    let split = MarkdownInline.styled("[**公式**サイト](https://example.com/a)")
    #expect(String(split.characters) == "公式サイト（https://example.com/a）")
  }

  @Test("行の中の記法として解けない文は、そのまま出す")
  func inlinePlain() {
    #expect(String(MarkdownInline.attributed("a_b_c と 5*3*2").characters) == "a_b_c と 5*3*2")
  }

  @Test("HTML のタグから作った強調は、英数字に挟まれていても斜体にする。文字の参照は1回だけ戻す")
  func htmlEmphasisAndEntities() {
    let italic = MarkdownInline.attributed("a<i>b</i>c")
    #expect(String(italic.characters) == "abc")
    #expect(
      italic.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
    #expect(String(MarkdownInline.attributed("&amp;lt; と 5*3*2").characters) == "&lt; と 5*3*2")
  }

  @Test("行の中のコードの中の「*」は書き換えない")
  func asteriskInCode() {
    #expect(
      String(MarkdownInline.attributed("`a*b*c` と x*y*z").characters) == "a*b*c と x*y*z")
    // 二重のバッククォートで囲んだコード（中に「`」を含む）の「*」も書き換えない
    #expect(
      String(MarkdownInline.attributed("``a*b`c*d`` と x*y").characters) == "a*b`c*d と x*y")
    // 閉じられていない「`」の後ろの「*」は、コードの外として書き換える（強調として解かない）
    #expect(
      String(MarkdownInline.attributed("a `b と 5*3*2").characters) == "a `b と 5*3*2")
  }

  @Test("行の中のコードには色と背景を付け、ほかの文には付けない")
  @MainActor
  func styledCode() {
    let text = MarkdownInline.styled("設計は `UsageStoreBudgetSource` による")
    let code = text.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }
    #expect(code.count == 1)
    #expect(code.allSatisfy { $0.foregroundColor != nil && $0.backgroundColor != nil })
    let plain = text.runs.filter { $0.inlinePresentationIntent?.contains(.code) != true }
    #expect(plain.allSatisfy { $0.foregroundColor == nil && $0.backgroundColor == nil })
  }
}
