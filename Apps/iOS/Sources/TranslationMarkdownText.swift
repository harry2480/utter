import SwiftUI
import UtterText

/// 翻訳タブの補足（解説・直したところ・相手が求めていること）と続きの質問の回答を、Markdown の見た目で出す（iTRN-03）。
///
/// ブロック（見出し・箇条書き・番号つき・引用・コード・区切り線・表）は `MarkdownBlocks` で分け、
/// 行の中の強調・コード・リンクは `AttributedString(markdown:)` で解く。表示だけを変える
/// （長押しの選択は段落ごとになるため、全体のコピーは元の文をコピーするボタンで行う）。
/// リンクは押せる形にせず、文字の後ろに行き先を添える（外から来た原文から作られるため、行き先を見せずに開かせない）
struct TranslationMarkdownText: View {
  let text: String
  var size: CGFloat = 15
  /// 引用の入れ子の深さ。深すぎる引用は文のまま出す（入れ子のたびに分け直して重くならないように）
  var quoteDepth = 0
  private static let maxQuoteDepth = 3

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(MarkdownBlocks.parse(text).enumerated()), id: \.offset) { _, block in
        view(for: block)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func view(for block: MarkdownBlock) -> some View {
    switch block {
    case .heading(let level, let text):
      paragraph(
        text, font: .system(size: level <= 2 ? size + 2 : size + 1, weight: .bold),
        codeSize: level <= 2 ? size + 2 : size + 1)
    case .paragraph(let text):
      paragraph(text)
    case .bullet(let depth, let text):
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("•").foregroundStyle(Color.utterAccent).accessibilityHidden(true)
        paragraph(text)
      }
      .font(.system(size: size))
      .padding(.leading, CGFloat(depth) * 16)
    case .numbered(let depth, let number, let text):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text("\(number).").monospacedDigit().foregroundStyle(Color.utterSecondary)
        paragraph(text)
      }
      .font(.system(size: size))
      .padding(.leading, CGFloat(depth) * 16)
    case .quote(let text):
      if quoteDepth < Self.maxQuoteDepth {
        HStack(spacing: 10) {
          RoundedRectangle(cornerRadius: 1.5)
            .fill(Color.utterSecondary.opacity(0.4))
            .frame(width: 3)
            .accessibilityHidden(true)
          AnyView(TranslationMarkdownText(text: text, size: size, quoteDepth: quoteDepth + 1))
            .foregroundStyle(Color.utterSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
      } else {
        // 深すぎる引用は枠を作らず、外した「>」も付けて原文のまま出す
        Text("> " + text)
          .font(.system(size: size))
          .foregroundStyle(Color.utterSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    case .code(let code):
      Text(code)
        .font(.system(size: max(size - 2, 11), design: .monospaced))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.utterBackground, in: RoundedRectangle(cornerRadius: 8))
    case .rule:
      Divider()
    case .table(let table):
      tableView(table)
    case .footnote(let label, let text):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text("[\(label)]").monospacedDigit()
        paragraph(text, font: .system(size: max(size - 2, 11)), codeSize: max(size - 2, 11))
      }
      .foregroundStyle(Color.utterSecondary)
    }
  }

  /// 表。セルは幅に上限を付けて折り返し、それでも狭い画面に入らないときだけ横にスクロールする
  private func tableView(_ table: MarkdownTable) -> some View {
    ScrollView(.horizontal) {
      Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
        GridRow {
          ForEach(Array(table.header.enumerated()), id: \.offset) { _, cell in
            Self.cell(Text(Self.styled(cell, size: max(size - 1, 11))).fontWeight(.semibold))
          }
        }
        Divider().gridCellUnsizedAxes(.horizontal)
        ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
          GridRow {
            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
              Self.cell(Text(Self.styled(cell, size: max(size - 1, 11))))
            }
          }
        }
      }
      .font(.system(size: max(size - 1, 11)))
      .padding(10)
    }
    .background(Color.utterBackground, in: RoundedRectangle(cornerRadius: 8))
  }

  private static func cell(_ text: Text) -> some View {
    text
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: 220, alignment: .leading)
  }

  private func paragraph(_ text: String, font: Font? = nil, codeSize: CGFloat? = nil) -> some View {
    Text(Self.styled(text, size: codeSize ?? size))
      .font(font ?? .system(size: size))
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// 行の中の書式を解く。リンクは外して、文字が行き先と違えば「文字（行き先）」にする。解けなければ文のまま
  /// 行の中のコードは、まわりの文字と同じ大きさの等幅にする
  static func styled(_ text: String, size: CGFloat = 15) -> AttributedString {
    var result =
      (try? AttributedString(
        markdown: MarkdownInlineCleanup.simplify(text),
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(text)
    var links: [(range: Range<AttributedString.Index>, url: URL)] = []
    for run in result.runs {
      guard let url = run.link else { continue }
      if let last = links.last, last.url == url, last.range.upperBound == run.range.lowerBound {
        links[links.count - 1].range = last.range.lowerBound..<run.range.upperBound
      } else {
        links.append((run.range, url))
      }
    }
    for (range, url) in links.reversed() {
      result[range].link = nil
      if String(result[range].characters) != url.absoluteString {
        result.insert(AttributedString("（\(url.absoluteString)）"), at: range.upperBound)
      }
    }
    for run in result.runs where run.inlinePresentationIntent?.contains(.code) == true {
      result[run.range].font = .system(size: size, design: .monospaced)
      result[run.range].foregroundColor = Color.utterAccent
    }
    return result
  }
}
