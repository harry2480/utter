import SwiftUI
import UtterText

/// Markdown の文を、見出し・箇条書き・コードなどの見た目で出す（訳案・回答など）。
///
/// ブロックは `MarkdownBlocks` で分け、行の中の強調・コード・リンクは `AttributedString(markdown:)` で解く。
/// 表示だけを変え、コピー・置き換えには元の文（Markdown の記法のまま）を使う。
struct MarkdownText: View {
  let text: String
  /// 本文の文字の大きさ。見出しはこれより少し大きくする
  var size: CGFloat = 13
  var lineSpacing: CGFloat = 3
  /// 引用の入れ子の深さ。`maxQuoteDepth` を超えた引用の中は分け直さず、文のまま出す（深い引用で読み直しを重ねない）
  var quoteDepth = 0
  static let maxQuoteDepth = 3

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(MarkdownBlocks.parse(text).enumerated()), id: \.offset) { _, block in
        view(for: block)
      }
    }
    .textSelection(.enabled)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func view(for block: MarkdownBlock) -> some View {
    switch block {
    case .heading(let level, let text):
      // 行の中の文字の大きさの指定が外側より優先されるため、見出しの書体は段落に渡す
      paragraph(text, font: .system(size: size * Self.headingScale(level), weight: .bold))
        .padding(.top, level <= 2 ? 4 : 0)
    case .paragraph(let text):
      paragraph(text)
    case .bullet(let depth, let text):
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Circle()
          .fill(UtterTheme.translationAccent)
          .frame(width: 5, height: 5)
          .accessibilityHidden(true)
        paragraph(text)
      }
      .padding(.leading, CGFloat(depth) * 16 + 2)
    case .numbered(let depth, let number, let text):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text("\(number).")
          .monospacedDigit()
          .foregroundStyle(UtterTheme.translationSecondaryText)
        paragraph(text)
      }
      .font(.system(size: size))
      .padding(.leading, CGFloat(depth) * 16)
    case .quote(let text):
      HStack(spacing: 10) {
        RoundedRectangle(cornerRadius: 1.5)
          .fill(UtterTheme.translationStroke)
          .frame(width: 3)
          .accessibilityHidden(true)
        // 引用の中も箇条書き・見出しなどに分けて出す（`> - 項目`）。深すぎる引用は文のまま出す
        Group {
          if quoteDepth < Self.maxQuoteDepth {
            AnyView(
              MarkdownText(
                text: text, size: size, lineSpacing: lineSpacing, quoteDepth: quoteDepth + 1))
          } else {
            Text(text).font(.system(size: size)).lineSpacing(lineSpacing)
          }
        }
        .foregroundStyle(UtterTheme.translationSecondaryText)
      }
      .fixedSize(horizontal: false, vertical: true)
    case .code(let code):
      Text(code)
        .font(.system(size: max(size - 1, 10), design: .monospaced))
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 8))
    case .rule:
      Rectangle()
        .fill(UtterTheme.translationStroke)
        .frame(height: 1)
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    case .table(let table):
      tableView(table)
    case .footnote(let label, let text):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text("[\(label)]")
          .monospacedDigit()
        Text(MarkdownInline.styled(text))
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .font(.system(size: max(size - 2, 10)))
      .foregroundStyle(UtterTheme.translationSecondaryText)
    }
  }

  /// 表。見出しの行は太字にし、行の間に線を引く。セルの中の強調・コード・リンクは本文と同じく解く
  private func tableView(_ table: MarkdownTable) -> some View {
    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
      GridRow {
        ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
          tableCell(cell, alignment: table.alignments[column]).fontWeight(.semibold)
        }
      }
      Divider().gridCellUnsizedAxes(.horizontal)
      ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
        GridRow {
          ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
            tableCell(cell, alignment: table.alignments[column])
          }
        }
        if rowIndex < table.rows.count - 1 {
          Divider().gridCellUnsizedAxes(.horizontal)
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 8))
  }

  private func tableCell(_ text: String, alignment: MarkdownTable.Alignment) -> some View {
    let frameAlignment: Alignment =
      switch alignment {
      case .leading: .leading
      case .center: .center
      case .trailing: .trailing
      }
    return Text(MarkdownInline.styled(text))
      .font(.system(size: max(size - 1, 10)))
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: frameAlignment)
      .gridColumnAlignment(
        alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
  }

  private func paragraph(_ text: String, font: Font? = nil) -> some View {
    Text(MarkdownInline.styled(text))
      .font(font ?? .system(size: size))
      .lineSpacing(lineSpacing)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  static func headingScale(_ level: Int) -> CGFloat {
    switch level {
    case 1: 1.25
    case 2: 1.15
    default: 1.05
    }
  }
}
