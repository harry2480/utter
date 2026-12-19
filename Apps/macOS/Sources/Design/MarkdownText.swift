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
        paragraph(text)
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
    }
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
