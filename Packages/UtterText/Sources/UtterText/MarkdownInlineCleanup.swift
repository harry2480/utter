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
    // 行の中のコードは目印に置き換えて守り、文の全体で整える（コードをまたぐタグの組・本当の行の頭と末尾を見分ける）
    let characters = Array(text)
    var codes: [String] = []
    var masked = ""
    var index = 0
    while index < characters.count {
      guard characters[index] == "`" else {
        masked.append(characters[index])
        index += 1
        continue
      }
      // 開いた「`」と同じ数の「`」が続くところまでをコードとみなす。閉じなければただの文字（Markdown と同じ）
      let run = backtickRun(characters, at: index)
      guard let close = closingBacktickRun(characters, length: run, after: index + run) else {
        masked += String(characters[index..<(index + run)])
        index += run
        continue
      }
      masked += "\(codeMarkOpen)\(codes.count)\(codeMarkClose)"
      codes.append(String(characters[index..<(close + run)]))
      index = close + run
    }
    // 目印は1回の走査で戻す（戻したコードの中にある目印と同じ文字は、展開し直さない）
    return replacing(
      "\(codeMarkOpen)([0-9]+)\(codeMarkClose)", in: simplifyOutsideCode(masked),
      caseInsensitive: false
    ) { groups in
      guard let number = Int(groups[1]), codes.indices.contains(number) else { return groups[0] }
      return codes[number]
    }
  }

  /// 行の中のコードの目印（私用の文字。応答の文には出てこない）
  private static let codeMarkOpen = "\u{E000}"
  private static let codeMarkClose = "\u{E001}"

  /// `index` から続く「`」の数
  private static func backtickRun(_ characters: [Character], at index: Int) -> Int {
    var end = index
    while end < characters.count, characters[end] == "`" { end += 1 }
    return end - index
  }

  /// `start` 以降で、ちょうど `length` 個続く「`」の始まり。なければ `nil`
  private static func closingBacktickRun(_ characters: [Character], length: Int, after start: Int)
    -> Int?
  {
    var index = start
    while index < characters.count {
      guard characters[index] == "`" else {
        index += 1
        continue
      }
      let run = backtickRun(characters, at: index)
      if run == length { return index }
      index += run
    }
    return nil
  }

  /// タグだけの行か（`<details>`・`</div>`・`<p align="center">` など。中身の文字がない）
  public static func isTagOnlyLine(_ trimmed: String) -> Bool {
    guard trimmed.hasPrefix("<"), !isHorizontalRuleTag(trimmed) else { return false }
    let stripped = replacing(tagPattern, in: trimmed, caseInsensitive: false) { _ in "" }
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
    "aside", "blockquote", "pre", "dd", "dt", "dl", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul",
    "ol",
  ].joined(separator: "|")

  /// タグだけの行と見なす、開き・閉じのタグ（ブロックの入れ物だけ）
  private static let blockTagPattern =
    "</?(?:details|summary|div|p|section|article|header|footer|aside|figure|figcaption|center|picture|source|blockquote|dl|dd|dt|ul|ol)(?:\\s[^<>]*)?/?>"

  /// 区切りの判定に使う、ブロックの入れ物のタグ
  private static var tagPattern: String { blockTagPattern }

  private static func simplifyOutsideCode(_ text: String) -> String {
    var text = text
    // 画像。説明があれば添える。URL の中の (…) も1組まで受ける
    text = replacing(#"!\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)"#, in: text, caseInsensitive: false) {
      groups in imageLabel(groups[1])
    }
    text = replacing(#"<img\b[^<>]*>"#, in: text, caseInsensitive: false) { groups in
      // alt は二重引用符・単一引用符・引用符なしのどれでも受ける
      var alt = ""
      _ = replacing(
        #"\balt\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+))"#, in: groups[0], caseInsensitive: true
      ) { found in
        if alt.isEmpty { alt = found[1] + found[2] + found[3] }
        return found[0]
      }
      return imageLabel(alt)
    }
    // 脚注の参照。正規表現の書き方（`[^0-9]`・`[^a-z]`）は参照とみなさない
    text = replacing(
      #"\[\^(?!.-.\])([^\]\s]+)\]"#, in: text, caseInsensitive: false
    ) { groups in
      "[\(groups[1])]"
    }
    // 開きと閉じがそろったタグだけを、書式は Markdown に直し、ほかは外す（入れ子は内側から順に）
    let paired = "<(\(pairedTags))(?:\\s[^<>]*)?>((?:(?!<\\1[\\s>]).)*?)</\\1>"
    for _ in 0..<8 {
      let next = replacing(paired, in: text, caseInsensitive: false) { groups in
        let inner = groups[2]
        // 中身の前後の空白は記号の外に出す（`** 注意 **` は強調にならない）
        let core = inner.trimmingCharacters(in: .whitespaces)
        let leading = inner.prefix { $0 == " " || $0 == "\t" }
        let trailing = String(inner.reversed().prefix { $0 == " " || $0 == "\t" })
        func wrapped(_ mark: String) -> String {
          core.isEmpty ? inner : "\(leading)\(mark)\(core)\(mark)\(trailing)"
        }
        switch groups[1] {
        case "b", "strong", "h1", "h2", "h3", "h4", "h5", "h6": return wrapped("**")
        case "i", "em": return wrapped("*")
        case "code", "kbd", "samp":
          // 中身の「`」の並びより長い「`」で囲む（中身の「`」で閉じない）
          let longest = core.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
          guard longest > 0 else { return wrapped("`") }
          let fence = String(repeating: "`", count: longest + 1)
          return core.isEmpty ? inner : "\(leading)\(fence) \(core) \(fence)\(trailing)"
        default: return inner
        }
      }
      if next == text { break }
      text = next
    }
    // 行の頭・行の末尾に1つだけ残ったブロックの入れ物のタグ（`<details><summary>補足</summary>` の `<details>` など）は外す。
    // 文の中のタグ（`Use <div> for layout`）は話題として残す
    text = replacing(
      "(?m)^(?:[ \\t]*\(blockTagPattern))+|(?:\(blockTagPattern)[ \\t]*)+$", in: text,
      caseInsensitive: false
    ) { _ in "" }
    // 改行のタグ（開きと閉じのタグを直した後に置き換える。`<b>x<br>y</b>` も太字にする）
    text = replacing(#"<br\s*/?>"#, in: text, caseInsensitive: false) { _ in "\n" }
    // 文字の参照（`&amp;` など）は、表示の Markdown の解析が戻すため、ここでは戻さない（二重に戻さない）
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
