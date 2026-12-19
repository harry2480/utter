import Foundation

/// 表示のための Markdown のブロック（見出し・段落・箇条書き・番号つき・引用・コード・区切り線）。
///
/// 訳案・解説・回答を画面に出すときに、行の単位でブロックに分けるだけに使う。強調・コード・リンクなどの
/// 行の中の書式は表示する側（`AttributedString(markdown:)`）で解く。文の中身は変えず、コピーには元の文を使う。
/// 届いている途中の文でも分けられるよう、閉じていないコードの囲みは最後までをコードとして扱う。
public enum MarkdownBlock: Hashable, Sendable {
  /// 見出し（`#` の数。1〜6）
  case heading(level: Int, text: String)
  /// 段落。続く行は改行のまま1つの段落にまとめる
  case paragraph(String)
  /// 箇条書きの1項目。`depth` は字下げの深さ（0から）
  case bullet(depth: Int, text: String)
  /// 番号つきの1項目。`number` は原文に書かれた番号
  case numbered(depth: Int, number: Int, text: String)
  /// 引用（`>`）。続く行は1つにまとめる
  case quote(String)
  /// コードの囲み（```・~~~）の中身。言語の指定は表示に使わない
  case code(String)
  /// 区切り線（`---`・`***`・`___`）
  case rule
}

public enum MarkdownBlocks {
  /// 文をブロックに分ける。空の文なら空の配列
  public static func parse(_ text: String) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    var paragraph: [String] = []
    var quote: [String] = []
    var code: (fence: String, lines: [String])?

    func flush() {
      if !paragraph.isEmpty {
        blocks.append(.paragraph(paragraph.joined(separator: "\n")))
        paragraph = []
      }
      if !quote.isEmpty {
        blocks.append(.quote(quote.joined(separator: "\n")))
        quote = []
      }
    }

    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
      separator: "\n", omittingEmptySubsequences: false)
    for rawLine in lines {
      let line = String(rawLine)
      if let open = code {
        if Self.isClosingFence(line, fence: open.fence) {
          blocks.append(.code(open.lines.joined(separator: "\n")))
          code = nil
        } else {
          code?.lines.append(line)
        }
        continue
      }
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty {
        flush()
        continue
      }
      if let fence = Self.openingFence(trimmed) {
        flush()
        code = (fence, [])
        continue
      }
      if Self.isRule(trimmed) {
        flush()
        blocks.append(.rule)
        continue
      }
      if let heading = Self.heading(trimmed) {
        flush()
        blocks.append(heading)
        continue
      }
      if let item = Self.listItem(line) {
        flush()
        blocks.append(item)
        continue
      }
      if let quoted = Self.quoteLine(trimmed) {
        if !paragraph.isEmpty {
          blocks.append(.paragraph(paragraph.joined(separator: "\n")))
          paragraph = []
        }
        quote.append(quoted)
        continue
      }
      if !quote.isEmpty {
        blocks.append(.quote(quote.joined(separator: "\n")))
        quote = []
      }
      paragraph.append(trimmed)
    }
    flush()
    if let open = code {
      blocks.append(.code(open.lines.joined(separator: "\n")))
    }
    return blocks
  }

  // MARK: - 行の判定

  /// コードの囲みの開始（```・~~~ が3つ以上）。囲みの記号の並びを返す
  static func openingFence(_ trimmed: String) -> String? {
    for mark in ["`", "~"] {
      let run = trimmed.prefix { String($0) == mark }
      if run.count >= 3 {
        // ``` の後ろの言語の指定に ` が入るものは、行の中のコードとみなす
        if mark == "`", trimmed.dropFirst(run.count).contains("`") { return nil }
        return String(run)
      }
    }
    return nil
  }

  static func isClosingFence(_ line: String, fence: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard let mark = fence.first else { return false }
    return trimmed.count >= fence.count && trimmed.allSatisfy { $0 == mark }
  }

  static func isRule(_ trimmed: String) -> Bool {
    let marks = trimmed.filter { $0 != " " }
    guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
    return marks.allSatisfy { $0 == first }
  }

  static func heading(_ trimmed: String) -> MarkdownBlock? {
    let hashes = trimmed.prefix { $0 == "#" }
    guard (1...6).contains(hashes.count) else { return nil }
    let rest = trimmed.dropFirst(hashes.count)
    guard rest.isEmpty || rest.first == " " else { return nil }
    var text = rest.trimmingCharacters(in: .whitespaces)
    // 後ろの閉じの # は除く（`## 見出し ##`）
    if text.hasSuffix("#") {
      let stripped = String(text.reversed().drop { $0 == "#" }.reversed())
      if stripped.isEmpty || stripped.hasSuffix(" ") {
        text = stripped.trimmingCharacters(in: .whitespaces)
      }
    }
    return .heading(level: hashes.count, text: text)
  }

  static func listItem(_ line: String) -> MarkdownBlock? {
    let indent = line.prefix { $0 == " " || $0 == "\t" }
    let width = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    let depth = min(width / 2, 3)
    let rest = line.dropFirst(indent.count)
    if let mark = rest.first, "-*+•・".contains(mark) {
      let afterMark = rest.dropFirst()
      // 「・」は後ろに空白がなくても項目とみなす（日本語の箇条書き）
      if mark == "・" || afterMark.first == " " || afterMark.first == "\t" {
        let text = afterMark.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .bullet(depth: depth, text: text)
      }
      return nil
    }
    let digits = rest.prefix { $0.isASCII && $0.isNumber }
    guard (1...9).contains(digits.count), let number = Int(digits) else { return nil }
    let afterDigits = rest.dropFirst(digits.count)
    guard let delimiter = afterDigits.first, delimiter == "." || delimiter == ")",
      afterDigits.dropFirst().first == " "
    else { return nil }
    let text = afterDigits.dropFirst().trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return nil }
    return .numbered(depth: depth, number: number, text: text)
  }

  static func quoteLine(_ trimmed: String) -> String? {
    guard trimmed.hasPrefix(">") else { return nil }
    return trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
  }
}
