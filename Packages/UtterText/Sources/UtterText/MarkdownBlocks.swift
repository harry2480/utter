import Foundation

/// 表示のための Markdown のブロック（見出し・段落・箇条書き・番号つき・引用・コード・区切り線・表）。
///
/// 訳案・解説・回答を画面に出すときに、行の単位でブロックに分けるだけに使う。強調・コード・リンクなどの
/// 行の中の書式は表示する側（`AttributedString(markdown:)`）で解く。文の中身は変えず、コピーには元の文を使う。
/// 届いている途中の文でも分けられるよう、閉じていないコードの囲みは最後までをコードとして扱う。
public enum MarkdownBlock: Hashable, Sendable {
  /// 見出し（`#` の数。1〜6）
  case heading(level: Int, text: String)
  /// 段落。続く行は改行のまま1つの段落にまとめる
  case paragraph(String)
  /// 箇条書きの1項目。`depth` は字下げの深さ（0から）。項目の続きの行は改行でつなぐ（空行を挟んだ字下げの行は空行でつなぐ）
  case bullet(depth: Int, text: String)
  /// 番号つきの1項目。`number` は原文に書かれた番号
  case numbered(depth: Int, number: Int, text: String)
  /// 引用（`>`）。続く行は1つにまとめる。中身は `>` を除いた Markdown で、表示する側で箇条書きなどに分け直す
  case quote(String)
  /// コードの囲み（```・~~~）の中身。言語の指定は表示に使わない
  case code(String)
  /// 区切り線（`---`・`***`・`___`）
  case rule
  /// 表（GitHub の書き方。見出しの行・`|---|` の区切りの行・本文の行）。セルの中の書式は表示する側で解く
  case table(MarkdownTable)
  /// 脚注の定義（`[^1]: 本文`）
  case footnote(label: String, text: String)
}

/// 表の中身。どの行も見出しと同じ列の数にそろえる（足りないセルは空、多いセルは捨てる）
public struct MarkdownTable: Hashable, Sendable {
  public enum Alignment: Hashable, Sendable {
    case leading, center, trailing
  }

  public let header: [String]
  public let alignments: [Alignment]
  public let rows: [[String]]

  public init(header: [String], alignments: [Alignment], rows: [[String]]) {
    let count = header.count
    self.header = header
    self.alignments = (0..<count).map { $0 < alignments.count ? alignments[$0] : .leading }
    self.rows = rows.map { row in (0..<count).map { $0 < row.count ? row[$0] : "" } }
  }
}

public enum MarkdownBlocks {
  /// 文をブロックに分ける。空の文なら空の配列
  public static func parse(_ text: String) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    var paragraph: [String] = []
    var quote: [String] = []
    var code: (fence: String, lines: [String])?
    /// 続きの行をつなげる箇条書きの項目（`blocks` の位置）と、その後に空行があったか
    var openItem: Int?
    var blankAfterItem = false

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
      separator: "\n", omittingEmptySubsequences: false
    ).map(String.init)
    var index = 0
    while index < lines.count {
      let line = lines[index]
      index += 1
      if code == nil, let table = Self.table(at: index - 1, in: lines) {
        flush()
        openItem = nil
        blocks.append(.table(table.table))
        index = table.next
        continue
      }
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
      // HTML のタグだけの行（`<details>`・`</div>` など）は空行として扱う。`<hr>` は区切り線にする
      if MarkdownInlineCleanup.isHorizontalRuleTag(trimmed) {
        flush()
        openItem = nil
        blocks.append(.rule)
        continue
      }
      if trimmed.isEmpty || MarkdownInlineCleanup.isTagOnlyLine(trimmed) {
        flush()
        if openItem != nil { blankAfterItem = true }
        continue
      }
      if let fence = Self.openingFence(trimmed) {
        flush()
        openItem = nil
        code = (fence, [])
        continue
      }
      if Self.isRule(trimmed) {
        flush()
        openItem = nil
        blocks.append(.rule)
        continue
      }
      if let heading = Self.heading(trimmed) {
        flush()
        openItem = nil
        blocks.append(heading)
        continue
      }
      if let item = Self.listItem(line) {
        flush()
        blocks.append(item)
        openItem = blocks.count - 1
        blankAfterItem = false
        continue
      }
      if let footnote = Self.footnoteDefinition(trimmed) {
        flush()
        openItem = nil
        blocks.append(footnote)
        continue
      }
      // 箇条書きの項目の続きの行。項目のすぐ後の行（字下げの有無を問わない）か、空行の後の字下げした行をつなぐ
      if let index = openItem, Self.quoteLine(trimmed) == nil {
        let indented = line.hasPrefix("  ") || line.hasPrefix("\t")
        if !blankAfterItem || indented {
          blocks[index] = Self.appending(
            trimmed, to: blocks[index], separator: blankAfterItem ? "\n\n" : "\n")
          blankAfterItem = false
          continue
        }
      }
      openItem = nil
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

  /// `start` の行から始まる表。見出しの行と区切りの行がそろったときだけ表にし、続く `|` の行を本文にする。
  /// 届いている途中で区切りの行がまだないときは表にしない（段落のまま出し、届いたら表にする）
  static func table(at start: Int, in lines: [String]) -> (table: MarkdownTable, next: Int)? {
    guard start + 1 < lines.count, let header = tableCells(lines[start]),
      let alignments = tableAlignments(lines[start + 1]), header.count == alignments.count
    else { return nil }
    var rows: [[String]] = []
    var next = start + 2
    while next < lines.count, let row = tableCells(lines[next]) {
      rows.append(row)
      next += 1
    }
    return (MarkdownTable(header: header, alignments: alignments, rows: rows), next)
  }

  /// 表の行のセル。区切りの `|` が1つ以上ある行を表の行とみなす（先頭の `|` はあってもなくてもよい）。
  /// 行の中のコード・`\|` の中の `|` では分けない。
  /// コードは同じ数の「`」で閉じられているときだけとみなす（閉じない「`」はただの文字）
  static func tableCells(_ line: String) -> [String]? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    let leadingPipe = trimmed.hasPrefix("|")
    guard !trimmed.isEmpty, trimmed != "|" else { return nil }
    // 先頭の | がない見出し・コードの囲み・区切り線・リスト・引用の行は、それぞれのブロックを優先する
    // （表を始めるときも、表の本文を読み進めるときも、その行で表を終える）
    if !leadingPipe, startsOtherBlock(line) { return nil }
    let characters = Array(leadingPipe ? trimmed.dropFirst() : trimmed[...])
    var splits = leadingPipe ? 1 : 0
    var cells: [String] = []
    var current = ""
    var index = 0
    var escaped = false
    while index < characters.count {
      let character = characters[index]
      if escaped {
        current.append(character)
        escaped = false
        index += 1
        continue
      }
      switch character {
      case "\\":
        escaped = true
        current.append(character)
        index += 1
      case "`":
        let run = backtickRun(characters, at: index)
        if let close = closingBacktickRun(characters, length: run, after: index + run) {
          // コードの中の `|` では分けない
          current.append(contentsOf: characters[index..<(close + run)])
          index = close + run
        } else {
          current.append(contentsOf: characters[index..<(index + run)])
          index += run
        }
      case "|":
        cells.append(current.trimmingCharacters(in: .whitespaces))
        current = ""
        splits += 1
        index += 1
      default:
        current.append(character)
        index += 1
      }
    }
    // `|` で区切られていない行は表の行ではない
    guard splits > 0 else { return nil }
    // 最後の `|` がない行も、残りを最後のセルにする
    let rest = current.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { cells.append(rest) }
    // `\|` は表示では `|` にする
    cells = cells.map { $0.replacingOccurrences(of: "\\|", with: "|") }
    return cells.isEmpty ? nil : cells
  }

  /// 表より優先するブロックの始まりの行か
  private static func startsOtherBlock(_ line: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    return openingFence(trimmed) != nil || isRule(trimmed) || heading(trimmed) != nil
      || listItem(line) != nil || quoteLine(trimmed) != nil
  }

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

  /// 区切りの行（`|---|:---:|---:|`）の列ごとの寄せ。区切りの行でなければ `nil`
  static func tableAlignments(_ line: String) -> [MarkdownTable.Alignment]? {
    guard let cells = tableCells(line) else { return nil }
    var alignments: [MarkdownTable.Alignment] = []
    for cell in cells {
      // 先頭の「:」（なくてもよい）・続く「-」・末尾の「:」（なくてもよい）の順のときだけ区切りとみなす
      let marks = cell.trimmingCharacters(in: .whitespaces)
      var inner = Substring(marks)
      if inner.hasPrefix(":") { inner = inner.dropFirst() }
      if inner.hasSuffix(":") { inner = inner.dropLast() }
      guard !inner.isEmpty, inner.allSatisfy({ $0 == "-" }) else { return nil }
      let leading = marks.hasPrefix(":")
      let trailing = marks.hasSuffix(":")
      alignments.append(
        leading && trailing ? .center : trailing ? .trailing : .leading)
    }
    return alignments
  }

  /// 箇条書きの項目に続きの行をつなぐ
  static func appending(_ line: String, to block: MarkdownBlock, separator: String) -> MarkdownBlock
  {
    switch block {
    case .bullet(let depth, let text): .bullet(depth: depth, text: text + separator + line)
    case .numbered(let depth, let number, let text):
      .numbered(depth: depth, number: number, text: text + separator + line)
    default: block
    }
  }

  /// 脚注の定義（`[^1]: 本文`）
  static func footnoteDefinition(_ trimmed: String) -> MarkdownBlock? {
    guard trimmed.hasPrefix("[^"), let close = trimmed.firstIndex(of: "]") else { return nil }
    let label = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close]
    let after = trimmed[trimmed.index(after: close)...]
    guard !label.isEmpty, !label.contains(" "), after.hasPrefix(":") else { return nil }
    return .footnote(
      label: String(label), text: after.dropFirst().trimmingCharacters(in: .whitespaces))
  }

  /// 引用の行の中身。`>` と、その後ろの空白1つだけを除き、残りの字下げ（入れ子の箇条書きなど）は残す
  static func quoteLine(_ trimmed: String) -> String? {
    guard trimmed.hasPrefix(">") else { return nil }
    var rest = trimmed.dropFirst()
    if rest.first == " " { rest = rest.dropFirst() }
    return String(rest)
  }
}
