import Foundation

/// 表示の前に、行の中の Markdown を画面で出せる形にそろえる（訳案・回答の表示だけに使い、コピーには元の文を使う）。
///
/// - 画像（`![説明](URL)`・`<img>`）は読み込まずに「［画像: 説明］」にする（この Mac から画像の URL へ接続しない）
/// - 脚注の参照（`[^1]`）は「[1]」にする
/// - よく使う HTML のタグは、開きと閉じがそろったときだけ、太字・斜体・コードの Markdown に直し、ほかの知っているタグは外す。
///   `<br>` は改行にし、`&amp;` などの文字の参照は文字に戻す。1つだけの `<div>`・知らない `<…>`（`Array<String>`・`List<I>` など）は
///   話題として書かれたものとみなしてそのまま残す
/// - 行の中のコード（`` ` `` の囲み）の中は変えない
public enum MarkdownInlineCleanup {
  public static func simplify(_ text: String) -> String {
    guard text.contains("<") || text.contains("![") || text.contains("[^") || text.contains("&")
    else { return text }
    var result = ""
    var outside = ""
    var inCode = false
    for character in text {
      if character == "`" {
        if inCode {
          result.append(character)
        } else {
          result += simplifyOutsideCode(outside)
          outside = ""
          result.append(character)
        }
        inCode.toggle()
        continue
      }
      if inCode { result.append(character) } else { outside.append(character) }
    }
    result += inCode ? outside : simplifyOutsideCode(outside)
    return result
  }

  /// タグだけの行か（`<details>`・`</div>`・`<p align="center">` など。中身の文字がない）
  public static func isTagOnlyLine(_ trimmed: String) -> Bool {
    guard trimmed.hasPrefix("<"), !isHorizontalRuleTag(trimmed) else { return false }
    let stripped = replacing(tagPattern, in: trimmed) { _ in "" }
    return stripped.trimmingCharacters(in: .whitespaces).isEmpty && stripped != trimmed
  }

  /// 区切り線のタグ（`<hr>`・`<hr/>`）だけの行か
  public static func isHorizontalRuleTag(_ trimmed: String) -> Bool {
    trimmed.range(of: #"^<hr\s*/?>$"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// 開きと閉じがそろったときだけ外す、知っているタグ（小文字だけ。`List<I>` などの型の書き方と取り違えない）
  private static let pairedTags = [
    "a", "abbr", "b", "big", "center", "cite", "code", "del", "details", "div", "em", "font", "i",
    "ins", "kbd", "mark", "p", "q", "s", "samp", "section", "small", "span", "strike", "strong",
    "sub", "summary", "sup", "u", "var", "figure", "figcaption", "article", "header", "footer",
    "aside", "blockquote", "pre", "dd", "dt", "dl",
  ].joined(separator: "|")

  /// タグだけの行と見なす、開き・閉じのタグ（ブロックの入れ物だけ）
  private static let blockTagPattern =
    "</?(?:details|summary|div|p|section|article|header|footer|aside|figure|figcaption|center|picture|source|blockquote|dl|dd|dt)(?:\\s[^<>]*)?/?>"

  /// 区切りの判定に使う、ブロックの入れ物のタグ
  private static var tagPattern: String { blockTagPattern }

  private static func simplifyOutsideCode(_ text: String) -> String {
    var text = text
    // 画像。説明があれば添える。URL の中の (…) も1組まで受ける
    text = replacing(#"!\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)"#, in: text, caseInsensitive: false) {
      groups in imageLabel(groups[1])
    }
    text = replacing(#"<img\b[^<>]*>"#, in: text, caseInsensitive: false) { groups in
      let alt = groups[0].range(of: #"alt\s*=\s*"([^"]*)""#, options: .regularExpression).map {
        String(groups[0][$0]).replacingOccurrences(
          of: #"^alt\s*=\s*"|"$"#, with: "", options: .regularExpression)
      }
      return imageLabel(alt ?? "")
    }
    // 脚注の参照
    text = replacing(#"\[\^([^\]\s]+)\]"#, in: text, caseInsensitive: false) { groups in
      "[\(groups[1])]"
    }
    // 改行のタグ
    text = replacing(#"<br\s*/?>"#, in: text, caseInsensitive: false) { _ in "\n" }
    // 開きと閉じがそろったタグだけを、書式は Markdown に直し、ほかは外す（入れ子は内側から順に）
    let paired = "<(\(pairedTags))(?:\\s[^<>]*)?>((?:(?!<\\1[\\s>]).)*?)</\\1>"
    for _ in 0..<8 {
      let next = replacing(paired, in: text, caseInsensitive: false) { groups in
        let inner = groups[2]
        switch groups[1] {
        case "b", "strong": return inner.isEmpty ? "" : "**\(inner)**"
        case "i", "em": return inner.isEmpty ? "" : "*\(inner)*"
        case "code", "kbd", "samp": return inner.isEmpty ? "" : "`\(inner)`"
        default: return inner
        }
      }
      if next == text { break }
      text = next
    }
    // 文字の参照（タグを直した後に戻す。`&lt;b&gt;` をタグとして扱わない）
    for (entity, character) in [
      ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"),
      ("&apos;", "'"), ("&amp;", "&"),
    ] {
      text = text.replacingOccurrences(of: entity, with: character)
    }
    return text
  }

  private static func imageLabel(_ alt: String) -> String {
    let alt = alt.trimmingCharacters(in: .whitespaces)
    return alt.isEmpty ? "［画像］" : "［画像: \(alt)］"
  }

  /// 正規表現で見つけた所を置き換える。`groups[0]` が全体
  private static func replacing(
    _ pattern: String, in text: String, caseInsensitive: Bool = true,
    with transform: ([String]) -> String
  ) -> String {
    guard
      let regex = try? NSRegularExpression(
        pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    else { return text }
    let nsText = text as NSString
    var result = ""
    var last = 0
    for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
      result += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
      let groups = (0..<match.numberOfRanges).map { index -> String in
        let range = match.range(at: index)
        return range.location == NSNotFound ? "" : nsText.substring(with: range)
      }
      result += transform(groups)
      last = match.range.location + match.range.length
    }
    result += nsText.substring(from: last)
    return result
  }
}
