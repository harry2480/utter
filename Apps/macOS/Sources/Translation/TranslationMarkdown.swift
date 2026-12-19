import Foundation
import SwiftUI

/// 行の中の Markdown の書式（強調・コード・リンク）を解く（訳案・解説・回答の表示, `MarkdownText`）
enum MarkdownInline {
  /// 画面に出す形。行の中のコード（`` ` `` の囲み）は、等幅の書体に加えて色と背景を付け、ほかの文と見分けられるようにする
  /// （SwiftUI はコードを等幅の書体にするだけで、日本語の文の中では見分けにくい）。
  /// リンクは押せる形にせず、文字の後ろに行き先を添える（訳案は外から来た原文から作られるため、行き先を見せずに開かせない）
  static func styled(_ text: String) -> AttributedString {
    var result = withoutLinks(attributed(text))
    for run in result.runs where run.inlinePresentationIntent?.contains(.code) == true {
      result[run.range].foregroundColor = UtterTheme.translationAccent
      result[run.range].backgroundColor = UtterTheme.translationCard
    }
    return result
  }

  /// リンクの印を外し、リンクの文字が行き先と違えば「文字（行き先）」の形にする
  static func withoutLinks(_ text: AttributedString) -> AttributedString {
    var result = text
    let links = result.runs.compactMap { run in run.link.map { (run.range, $0) } }
    for (range, url) in links.reversed() {
      result[range].link = nil
      let label = String(result[range].characters)
      let destination = url.absoluteString
      if label != destination {
        result.insert(AttributedString("（\(destination)）"), at: range.upperBound)
      }
    }
    return result
  }

  /// 改行・空白は文のまま残す。解けなければ文のまま
  static func attributed(_ text: String) -> AttributedString {
    (try? AttributedString(
      markdown: escapingIntrawordAsterisks(text),
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(text)
  }

  /// 英数字に挟まれた「*」（`5*3*2`・`a*b`）は強調の記号として解かないよう、`\*` にしておく。
  /// 行の中のコード（`` ` `` の囲み）の中はそのまま残す
  static func escapingIntrawordAsterisks(_ text: String) -> String {
    let characters = Array(text)
    var result = ""
    var inCode = false
    for (index, character) in characters.enumerated() {
      if character == "`" {
        inCode.toggle()
      } else if character == "*", !inCode, index > 0, index + 1 < characters.count,
        isASCIIAlphanumeric(characters[index - 1]), isASCIIAlphanumeric(characters[index + 1])
      {
        result.append("\\")
      }
      result.append(character)
    }
    return result
  }

  private static func isASCIIAlphanumeric(_ character: Character) -> Bool {
    character.isASCII && (character.isLetter || character.isNumber)
  }
}

/// 解説を行に分ける。行頭の箇条書きの記号（「・」「•」、後ろに空白のある「-」「*」「+」）は点に置き換えるため除き、
/// 空の行は捨てる。「**太字**」のような行の中の書式の記号は残す（表示で解く）
enum TranslationNoteLines {
  static func split(_ note: String?) -> [String] {
    guard let note else { return [] }
    return note.split(whereSeparator: \.isNewline)
      .map { strippingBullet($0.trimmingCharacters(in: .whitespaces)) }
      .filter { !$0.isEmpty }
  }

  private static func strippingBullet(_ line: String) -> String {
    guard let first = line.first else { return line }
    let rest = line.dropFirst()
    if "・•".contains(first)
      || ("-*+".contains(first) && (rest.isEmpty || rest.first?.isWhitespace == true))
    {
      return rest.trimmingCharacters(in: .whitespaces)
    }
    return line
  }
}
