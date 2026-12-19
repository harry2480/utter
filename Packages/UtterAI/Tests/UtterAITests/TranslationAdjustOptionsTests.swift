import Foundation
import Testing
import UtterCore
import UtterText

@testable import UtterAI

/// 翻訳の調整パネルの値（TRN-16）：翻訳スタイルとヨミガナ。送信先は Stub で、ネットワークに出ない
struct TranslationAdjustOptionsTests {
  private static let nonce = "N1"
  private let builder = TranslationPromptBuilder(makeNonce: { TranslationAdjustOptionsTests.nonce })
  private let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))

  private func marker(_ id: String) -> String { "@@\(Self.nonce):\(id)" }

  /// 英語の原文を日本語へ訳す依頼
  private func request(
    style: TranslationStyle = .natural, readings: Bool = true,
    target: TextLanguage = .japanese, kind: TranslationRequest.Kind = .translate,
    tones: [TranslationTone] = [.natural, .polite], keyPhrases: Bool = false
  ) -> TranslationRequest {
    TranslationRequest(
      source: "See you at the meeting tomorrow.", sourceLanguage: .english, targetLanguage: target,
      tones: tones, kind: kind, includesKeyPhrases: keyPhrases, translationStyle: style,
      includesReadings: readings)
  }

  private func translate(
    _ request: TranslationRequest, steps: [StubAIStreamingProvider.Step]
  ) async -> [TranslationEvent] {
    let router = TranslationRouter(
      sender: AIStreamingSender(provider: StubAIStreamingProvider(steps: steps)), builder: builder)
    var state = ConsentState()
    state.grant(.transmission(.translation(.claude)))
    let consent = state
    let allowed = allowed
    var events: [TranslationEvent] = []
    for await event in router.translate(
      request, consent: { consent }, budget: nil, sensitivity: { allowed }, didSend: { _ in })
    {
      events.append(event)
    }
    return events
  }

  private func finished(_ events: [TranslationEvent]) -> TranslationResult? {
    if case .finished(let result)? = events.last { result } else { nil }
  }

  private var candidatesText: String {
    "\(marker("natural"))\n明日の会議で会いましょう。\n\(marker("polite"))\n明日の会議でお目にかかります。\n"
      + "\(marker("note"))\n違いの説明。\n"
  }

  // MARK: 翻訳スタイル

  @Test("TRN-16: 翻訳スタイル（直訳・自然）を、トーンとは別の訳し方の方針として指示に入れる")
  func styleIsInPrompt() {
    let literal = builder.build(request(style: .literal, tones: [.natural, .literal])).system
    let natural = builder.build(request(style: .natural)).system
    #expect(literal.contains("訳し方の方針: 直訳"))
    #expect(!literal.contains("訳し方の方針: 自然"))
    #expect(natural.contains("訳し方の方針: 自然"))
    // トーンの指示は残す
    #expect(literal.contains("- literal: 直訳寄り"))
    #expect(literal.contains("トーンごとの言葉づかいの違いは保つ"))
  }

  @Test("TRN-16: 言い直しにも翻訳スタイルを入れ、戻し訳には入れない")
  func styleOnlyForTranslateAndAdjust() {
    let previous = [TranslationCandidate(tone: .natural, text: "明日の会議で会いましょう。")]
    let adjust = builder.build(
      request(style: .literal, kind: .adjust(previous: previous, adjustment: .shorter)))
    #expect(adjust.system.contains("訳し方の方針: 直訳"))
    let back = builder.build(request(style: .literal, kind: .backTranslate(previous[0])))
    #expect(!back.system.contains("訳し方の方針"))
  }

  @Test("多義語は文脈から意味を選ぶ指示を、翻訳と言い直しに入れ（直訳・自然とも）、戻し訳・わかりやすくには入れない")
  func wordSenseRulesOnlyForTranslateAndAdjust() {
    for style in [TranslationStyle.literal, .natural] {
      let system = builder.build(request(style: style)).system
      #expect(system.contains("訳語の選び方:"))
      #expect(system.contains("辞書の最初の訳語に決めず"))
    }
    let literal = builder.build(request(style: .literal)).system
    #expect(literal.contains("語の意味は文脈から選ぶ"))
    #expect(!literal.contains("語彙にできるだけ沿って"))

    let previous = [TranslationCandidate(tone: .natural, text: "明日の会議で会いましょう。")]
    let adjust = builder.build(
      request(kind: .adjust(previous: previous, adjustment: .shorter)))
    #expect(adjust.system.contains("訳語の選び方:"))
    let back = builder.build(request(kind: .backTranslate(previous[0])))
    #expect(!back.system.contains("訳語の選び方:"))
    let simplify = builder.build(request(kind: .simplify(previous[0])))
    #expect(!simplify.system.contains("訳語の選び方:"))
  }

  // MARK: ヨミガナ

  @Test("TRN-16: 訳す先が日本語のときだけ、トーンごとのヨミガナの区切りと書き方を求め、応答の上限を足す")
  func readingsInPromptOnlyForJapanese() {
    let japanese = request()
    #expect(japanese.includesReadings)
    let prompt = builder.build(japanese).system
    #expect(prompt.contains("@@N1:note\n@@N1:reading-natural\n@@N1:reading-polite"))
    #expect(prompt.contains("ひらがな"))

    let without = request(readings: false)
    #expect(!builder.build(without).system.contains("reading-"))
    #expect(
      TranslationPromptBuilder.maxTokens(for: japanese)
        == TranslationPromptBuilder.maxTokens(for: without)
        + TranslationReadingLimits.outputTokenAllowance(for: japanese))

    // 英語へ訳すとき・戻し訳では求めない
    let english = TranslationRequest(
      source: "明日の会議で会いましょう。", sourceLanguage: .japanese, targetLanguage: .english,
      includesReadings: true)
    #expect(!english.includesReadings)
    let back = request(
      kind: .backTranslate(TranslationCandidate(tone: .natural, text: "明日の会議で会いましょう。")))
    #expect(!back.includesReadings)
  }

  @Test("TRN-16: キーフレーズを求めるときは、ヨミガナの区切りをキーフレーズの前に置く")
  func readingsBeforeKeyPhrases() {
    let prompt = builder.build(request(keyPhrases: true)).system
    #expect(prompt.contains("@@N1:reading-polite\n@@N1:phrases"))
  }

  @Test("TRN-16: 届いたヨミガナは訳案とは別に返し、訳案の本文は変えない（置き換え・コピーに読みを入れない）")
  func readingsAreSeparateFromCandidates() async {
    let text =
      candidatesText
      + "\(marker("reading-natural"))\nあしたのかいぎであいましょう。\n"
      + "\(marker("reading-polite"))\nあしたのかいぎでおめにかかります。\n"
    let events = await translate(
      request(),
      steps: [.event(.text(text)), .event(.finished(TokenUsage(inputTokens: 1, outputTokens: 1)))])
    let result = finished(events)
    #expect(
      result?.candidates == [
        TranslationCandidate(tone: .natural, text: "明日の会議で会いましょう。"),
        TranslationCandidate(tone: .polite, text: "明日の会議でお目にかかります。"),
      ])
    #expect(result?.readings[.natural] == "あしたのかいぎであいましょう。")
    #expect(result?.readings[.polite] == "あしたのかいぎでおめにかかります。")
    // 途中の訳案にも読みを混ぜない
    for event in events {
      if case .partial(let draft) = event {
        #expect(draft.candidates.allSatisfy { !$0.text.contains("あした") })
      }
    }
  }

  @Test("TRN-16: 漢字を含む・空の・長すぎる・重複したヨミガナは使わず、訳案は捨てない")
  func unusableReadingsAreDropped() async {
    let kanji =
      candidatesText + "\(marker("reading-natural"))\n明日（あした）のかいぎ\n"
      + "\(marker("reading-polite"))\n\n"
    let first = finished(
      await translate(
        request(),
        steps: [
          .event(.text(kanji)), .event(.finished(TokenUsage(inputTokens: 1, outputTokens: 1))),
        ]))
    #expect(first?.candidates.count == 2)
    #expect(first?.readings.isEmpty == true)

    let long =
      candidatesText + "\(marker("reading-natural"))\n"
      + String(repeating: "あ", count: 200) + "\n"
    let second = finished(
      await translate(
        request(),
        steps: [
          .event(.text(long)), .event(.finished(TokenUsage(inputTokens: 1, outputTokens: 1))),
        ]))
    #expect(second?.readings.isEmpty == true)

    let duplicated =
      candidatesText + "\(marker("reading-natural"))\nあした\n\(marker("reading-natural"))\nあす\n"
    let third = finished(
      await translate(
        request(),
        steps: [
          .event(.text(duplicated)), .event(.finished(TokenUsage(inputTokens: 1, outputTokens: 1))),
        ]))
    #expect(third?.candidates.count == 2)
    #expect(third?.readings.isEmpty == true)
  }

  @Test("TRN-16: 漢字の踊り字（々）を含むヨミガナは使わず、かなだけの読みは使う")
  func readingsWithIterationMarkAreDropped() {
    #expect(!TranslationValidator.isUsableReading("とき々。", for: "時々。"))
    #expect(!TranslationValidator.isUsableReading("ひと〻", for: "人々"))
    #expect(TranslationValidator.isUsableReading("ときどき。", for: "時々。"))
  }

  @Test("TRN-16: ヨミガナを求めていなければ、届いたヨミガナは使わない")
  func readingsIgnoredWhenNotRequested() async {
    let text = candidatesText + "\(marker("reading-natural"))\nあしたのかいぎであいましょう。\n"
    let result = finished(
      await translate(
        request(readings: false),
        steps: [
          .event(.text(text)), .event(.finished(TokenUsage(inputTokens: 1, outputTokens: 1))),
        ]))
    #expect(result?.candidates.count == 2)
    #expect(result?.readings.isEmpty == true)
  }

  @Test("TRN-16: ヨミガナの途中で打ち切られたら、訳案と届き終えたヨミガナを使い、書きかけのヨミガナは使わない")
  func truncatedInReadings() async {
    let text =
      candidatesText + "\(marker("reading-natural"))\nあしたのかいぎであいましょう。\n"
      + "\(marker("reading-polite"))\nあしたのかいぎで"
    let usage = TokenUsage(inputTokens: 1, outputTokens: 1)
    let events = await translate(
      request(), steps: [.event(.text(text)), .event(.usage(usage)), .event(.failed(.truncated))])
    let result = finished(events)
    #expect(result?.candidates.count == 2)
    #expect(result?.readings == [.natural: "あしたのかいぎであいましょう。"])

    // 次のヨミガナの区切りの行の途中で打ち切られたら、その前の届き終えたヨミガナは使う
    for tail in ["@@N1:reading-polite", "@@N1:rea", "@@"] {
      let atMarker =
        candidatesText + "\(marker("reading-natural"))\nあしたのかいぎであいましょう。\n" + tail
      let salvaged = finished(
        await translate(
          request(), steps: [.event(.text(atMarker)), .event(.failed(.truncated))]))
      #expect(salvaged?.readings == [.natural: "あしたのかいぎであいましょう。"])
    }

    // 同じヨミガナの区切りの行で打ち切られたら、改行の前でも重複として扱い、ヨミガナを使わない
    let duplicated =
      candidatesText + "\(marker("reading-natural"))\nあした\n\(marker("reading-natural"))"
    let dropped = finished(
      await translate(request(), steps: [.event(.text(duplicated)), .event(.failed(.truncated))]))
    #expect(dropped?.candidates.count == 2)
    #expect(dropped?.readings.isEmpty == true)

    // ヨミガナを求めていないのに区切りの途中で打ち切られたら、これまでどおり打ち切りとして扱う
    let unrequested = await translate(
      request(readings: false),
      steps: [.event(.text(text)), .event(.failed(.truncated))])
    #expect(unrequested.last == .failed(.stream(.truncated)))
  }

  @Test(
    "TRN-16: ヨミガナの区切りの行（その書き始め）で打ち切られても、訳案・解説がそろっていれば訳案を使う",
    arguments: ["@@N1:reading-natural", "@@N1:rea", "@@"])
  func truncatedAtReadingMarker(tail: String) async {
    let events = await translate(
      request(), steps: [.event(.text(candidatesText + tail)), .event(.failed(.truncated))])
    #expect(finished(events)?.candidates.count == 2)
    #expect(finished(events)?.note == "違いの説明。")
    #expect(finished(events)?.readings == [:])
  }

  @Test("TRN-11: 結果の文字列表現にヨミガナの本文を出さない")
  func descriptionHidesReadings() {
    let result = TranslationResult(
      candidates: [], note: nil, backTranslation: nil, readings: [.natural: "ひみつのよみ"], usage: nil)
    #expect(!String(describing: result).contains("ひみつ"))
    #expect(!String(reflecting: result).contains("ひみつ"))
  }
}
