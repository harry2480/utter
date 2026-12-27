import Testing
import UtterText

@testable import UtterAI

/// 訳案の Markdown の保持と、解説（補足）の書き方の指示
struct TranslationPromptRulesTests {
  private let builder = TranslationPromptBuilder(makeNonce: { "N" })
  private let request = TranslationRequest(
    source: "- **major**: fixed in `start()`", sourceLanguage: .english, targetLanguage: .japanese)

  @Test("戻し訳は解説を求めず、解説の分のトークンも足さない")
  func backTranslationHasNoNote() {
    let back = TranslationRequest(
      source: request.source, sourceLanguage: .english, targetLanguage: .japanese,
      kind: .backTranslate(.init(tone: .natural, text: "- **重大**: 修正済み")))
    #expect(!builder.build(back).system.contains("訳し方の補足"))
    #expect(TranslationPromptBuilder.maxTokens(for: back) == 1_024)
    #expect(
      TranslationPromptBuilder.maxTokens(for: request)
        == 1_024 + TranslationPromptBuilder.noteTokenAllowance)
  }
}
