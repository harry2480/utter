import Testing
import UtterText

@testable import UtterAI

/// 訳案の Markdown の保持と、解説（補足）の書き方の指示
struct TranslationPromptRulesTests {
  private let builder = TranslationPromptBuilder(makeNonce: { "N" })
  private let request = TranslationRequest(
    source: "- **major**: fixed in `start()`", sourceLanguage: .english, targetLanguage: .japanese)

  @Test("原文の Markdown の記法と構造を訳案でも保たせ、訳案全体はコードブロックで囲ませない")
  func keepsMarkdown() {
    let system = builder.build(request).system
    #expect(system.contains("同じ記法と構造"))
    #expect(system.contains("訳案全体をコードブロックで囲まない"))
  }

  @Test("解説は、この原文に固有の具体的な判断を2〜4項目で書かせる")
  func concreteNotes() {
    let system = builder.build(request).system
    #expect(system.contains(":note の後には、訳し方の補足を日本語で2〜4項目"))
    #expect(system.contains("専門用語"))
    #expect(!system.contains("1〜2文だけ"))
  }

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
