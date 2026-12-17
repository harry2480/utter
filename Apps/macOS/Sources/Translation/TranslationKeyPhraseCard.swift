import SwiftUI
import UtterAI

/// 訳案のカードの下に出すキーフレーズのカード（TRN-15）。
///
/// 見出し（「キーフレーズ」「by AI」と開閉の矢印）の下に、語ごとに、語と「頻出」の印・発音記号・品詞のタグと意味・例文と訳・類語を出す。
/// 色は翻訳ウィンドウの面（`TranslationPanelPalette`。文字は 4.5:1 以上）の中から使う（画面の案の品詞ごとの色付きのタグは、
/// 白い文字のコントラストが足りないため、枠のタグにする）。表示するだけで、置き換え・コピーのキー操作の対象にはしない
struct TranslationKeyPhraseCard: View {
  let phrases: [TranslationKeyPhrase]
  let isExpanded: Bool
  let toggle: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if isExpanded {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(Array(phrases.enumerated()), id: \.offset) { _, phrase in
            TranslationKeyPhraseRow(phrase: phrase)
          }
        }
        .padding(.bottom, 4)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, isExpanded ? 4 : 2)
    .background(UtterTheme.translationRow, in: RoundedRectangle(cornerRadius: 22))
    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(UtterTheme.translationStroke))
  }

  private var header: some View {
    Button(action: toggle) {
      HStack(spacing: 8) {
        Text("キーフレーズ")
          .font(.callout)
        Text("by AI")
          .font(.caption2)
          .padding(.horizontal, 8)
          .padding(.vertical, 1)
          .overlay(
            Capsule().strokeBorder(
              UtterTheme.translationStroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        Spacer()
        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
          .accessibilityHidden(true)
      }
      .foregroundStyle(UtterTheme.translationSecondaryText)
      .padding(.horizontal, 6)
      .padding(.bottom, 10)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("キーフレーズ（AI による）")
    .accessibilityValue(isExpanded ? "開いています" : "閉じています")
    .accessibilityHint("押すと開閉します")
    .help(isExpanded ? "キーフレーズを閉じる" : "キーフレーズを開く")
  }
}

/// キーフレーズ1つ
private struct TranslationKeyPhraseRow: View {
  let phrase: TranslationKeyPhrase

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        Text(phrase.phrase)
          .font(.system(size: 16, weight: .bold))
          .textSelection(.enabled)
        Spacer()
        if phrase.isFrequent {
          HStack(spacing: 5) {
            Circle()
              .fill(UtterTheme.translationAccent)
              .frame(width: 6, height: 6)
              .accessibilityHidden(true)
            Text("頻出")
          }
          .font(.caption2.weight(.semibold))
          .foregroundStyle(UtterTheme.translationAccent)
          .padding(.horizontal, 9)
          .padding(.vertical, 2)
          .background(UtterTheme.translationSelectedRow, in: Capsule())
        }
      }
      if let pronunciation = phrase.pronunciation {
        Text(pronunciation)
          .font(.caption)
          .foregroundStyle(UtterTheme.translationSecondaryText)
          .textSelection(.enabled)
          .accessibilityLabel("発音")
          .accessibilityValue(pronunciation)
      }
      ForEach(Array(phrase.meanings.enumerated()), id: \.offset) { _, meaning in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(TranslationMessage.name(of: meaning.partOfSpeech))
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(UtterTheme.translationStroke))
          Text(meaning.text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
      }
      if let example = phrase.example {
        VStack(alignment: .leading, spacing: 2) {
          Text(example.sentence)
            .font(.callout)
          Text(example.translation)
            .font(.caption)
            .foregroundStyle(UtterTheme.translationSecondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(UtterTheme.translationStroke))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("例文")
        // 結合した子の読み上げは label で上書きされるため、例文と訳は値として渡す
        .accessibilityValue("\(example.sentence)\n\(example.translation)")
      }
      if !phrase.synonyms.isEmpty {
        // 丸い札で並べ、1行に収まらなければ「・」でつないで折り返す
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            synonymsLabel
            ForEach(phrase.synonyms, id: \.self) { synonym in
              Text(synonym)
                .font(.caption)
                .padding(.horizontal, 11)
                .padding(.vertical, 2)
                .overlay(Capsule().strokeBorder(UtterTheme.translationStroke))
            }
          }
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            synonymsLabel
            Text(phrase.synonyms.joined(separator: "・"))
              .font(.caption)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(UtterTheme.translationCard, in: RoundedRectangle(cornerRadius: 18))
  }

  private var synonymsLabel: some View {
    Text("類語")
      .font(.caption)
      .foregroundStyle(UtterTheme.translationSecondaryText)
  }
}
