import Testing

@testable import UtterText

/// 選択テキストの言語の判定（TRN-03, #440）。端末の中だけで判定する
struct LanguageDetectionTests {
  private let detector = NaturalLanguageDetector()

  @Test(
    "TRN-03: 日本語・英語・韓国語・中国語（簡体字）・スペイン語を判定する",
    arguments: [
      ("明日の会議は10時からに変更になりました。資料は前日までに共有します。", TextLanguage.japanese),
      (
        "The meeting tomorrow has been moved to ten o'clock. I will share the slides beforehand.",
        .english
      ),
      ("내일 회의는 10시로 변경되었습니다. 자료는 전날까지 공유하겠습니다.", .korean),
      ("明天的会议改到十点了。我会在前一天把资料发给大家。", .simplifiedChinese),
      (
        "La reunión de mañana se ha cambiado a las diez. Compartiré los documentos el día anterior.",
        .spanish
      ),
    ])
  func detectsLanguages(_ text: String, _ expected: TextLanguage) {
    #expect(detector.detect(text) == .language(expected))
  }

  @Test("TRN-03: 短い日本語も判定する")
  func detectsShortJapanese() {
    #expect(detector.detect("ありがとうございます") == .language(.japanese))
  }

  @Test(
    "TRN-03: 短すぎる・文字がないときは判定しない",
    arguments: ["", "  ", "a", "123 456", "!!?", "😀😀"])
  func unknownForTooShort(_ text: String) {
    #expect(detector.detect(text) == .unknown)
  }

  @Test(
    "TRN-03: 複数の言語が混ざっているときは判定しない",
    arguments: ["Hello there こんにちは 안녕하세요 hola amigo", "Thanks! ありがとう", "OK です"])
  func unknownForMixed(_ text: String) {
    #expect(detector.detect(text) == .unknown)
  }

  @Test("TRN-03: 確からしさが足りないときは判定しない")
  func unknownForLowConfidence() {
    let strict = NaturalLanguageDetector(minimumConfidence: 0.999_999)
    #expect(strict.detect("Muy bien, gracias") == .unknown)
  }

  @Test("TRN-03: 日本語の文に短い英字が混ざっていても日本語と判定する")
  func japaneseWithSomeLatin() {
    #expect(detector.detect("この PR をマージしておいてください。よろしくお願いします。") == .language(.japanese))
  }

  @Test(
    "TRN-03: 開発の文章のように英字の識別子・用語が多い日本語の文も、仮名が十分にあれば日本語と判定する",
    arguments: [
      "minor (翻訳の予約が他機能の予算チェックをブロックする): ここでは変更していない。UsageStoreBudgetSource の共通設計であり、refinement と rewrite でも使われる",
      "PR #514 の TranslationWindowView で closeButton を上の段に置き、sourceText を1行に畳むように変更しました",
      "PR #514 の translation_window_view で close-button を上の段に置き、source.text を1行に畳むように変更しました",
    ])
  func japaneseWithManyLatinTerms(_ text: String) {
    #expect(detector.detect(text) == .language(.japanese))
  }

  @Test(
    "TRN-03: ハングル（半角・拡張字母を含む）が混ざる文は、英字が多い日本語の例外で日本語にしない",
    arguments: [
      "\u{FFA1}\u{FFA1}\u{FFA1}\u{FFA1}\u{FFA1}", "\u{A960}\u{A960}\u{A960}",
      "\u{D7B0}\u{D7B0}\u{D7B0}",
    ])
  func mixedJapaneseRejectsHangul(_ hangul: String) {
    let text =
      "PR #514 の TranslationWindowView で closeButton を上の段に置き、sourceText を1行に畳むように変更しました \(hangul)"
    #expect(detector.detect(text) != .language(.japanese))
  }

  @Test(
    "TRN-03: キリル文字などほかの用字が混ざる文・英文に日本語を引用しただけの文は、英字の多い日本語の例外で日本語にしない",
    arguments: [
      "Пожалуйста переведите ありがとうございます",
      "Please translate ありがとうございます",
      "Please translate \"こんにちは\" and \"さようなら\".",
      "こんにちは means hello and さようなら means goodbye in English.",
    ])
  func mixedJapaneseRejectsOtherScriptsAndQuotes(_ text: String) {
    #expect(detector.detect(text) != .language(.japanese))
  }

  @Test("TRN-03: 英語の文に日本語の語が少し混ざっているだけなら日本語としない")
  func englishWithFewJapanese() {
    #expect(
      detector.detect("Please review the translation board change (翻訳の板) before we merge it today.")
        != .language(.japanese))
  }

  @Test("TRN-03: URL・コードは手がかりにせず、本文の言語で判定する")
  func ignoresURLsAndCode() {
    let text =
      "詳しくは https://example.com/docs/getting-started/install を見てください `npm install --save-dev`"
    #expect(detector.detect(text) == .language(.japanese))
    #expect(
      NaturalLanguageDetector.removingUnhelpfulSpans("見て https://example.com ください")
        .contains("example") == false)
    // scheme が大文字でも小文字でも、同じ本文が残る
    let upper = "詳しくは HTTPS://example.com/docs/getting-started/install を見てください"
    #expect(
      NaturalLanguageDetector.removingUnhelpfulSpans(upper)
        == NaturalLanguageDetector.removingUnhelpfulSpans(upper.replacing("HTTPS", with: "https")))
    // URL だけの文は判定しない
    #expect(detector.detect("https://example.com/path") == .unknown)
  }

  @Test("TRN-03: 原文がすでに訳す先の言語なら送らない。判定できないときは送ってよい")
  func alreadyInTarget() {
    #expect(TranslationLanguageCheck.isAlreadyInTarget(.language(.japanese), target: .japanese))
    #expect(!TranslationLanguageCheck.isAlreadyInTarget(.language(.english), target: .japanese))
    #expect(!TranslationLanguageCheck.isAlreadyInTarget(.unknown, target: .japanese))
    // 地域の違いは同じ言語とみなす
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.english), target: TextLanguage(rawValue: "en-US")))
    // BCP 47 のタグは大文字小文字を区別しない。区切りの `_` も受け付ける
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.english), target: TextLanguage(rawValue: "EN-US")))
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh-hans")))
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh_Hans_CN")))
    #expect(
      !TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "ZH-HANT")))
    // 中国語の簡体字と繁体字は別の言語として扱う（訳し分けられるようにする）
    #expect(
      !TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: .traditionalChinese))
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh")))
    // 用字は言語（と拡張言語）のすぐ後ろだけを見る。私用部分・変種の4文字は用字としない
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh-x-test")))
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh-CN-x-test")))
    #expect(
      TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh-cmn-Hans-CN")))
    #expect(
      !TranslationLanguageCheck.isAlreadyInTarget(
        .language(.simplifiedChinese), target: TextLanguage(rawValue: "zh-cmn-Hant")))
    #expect(TextLanguage(rawValue: "de-DE-1996").script == nil)
    #expect(TextLanguage(rawValue: "en-x-abcd").script == nil)
    #expect(TextLanguage(rawValue: "sr-Latn-RS").script == "latn")
  }

  @Test("TRN-03: Stub は決めた結果を返す")
  func stub() {
    #expect(StubLanguageDetector(.language(.korean)).detect("x") == .language(.korean))
    #expect(
      StubLanguageDetector { $0.isEmpty ? .unknown : .language(.english) }.detect("") == .unknown)
  }
}
