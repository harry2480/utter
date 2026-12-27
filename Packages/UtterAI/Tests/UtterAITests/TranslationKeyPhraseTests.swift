import Foundation
import Testing
import UtterCore
import UtterText

@testable import UtterAI

/// キーフレーズ（TRN-15）。訳案と同じ1回の応答で求め、壊れていても訳案は捨てない。送信先は Stub で、ネットワークに出ない
struct TranslationKeyPhraseTests {
  private static let nonce = "N1"
  private let builder = TranslationPromptBuilder(makeNonce: { TranslationKeyPhraseTests.nonce })
  private let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))

  private var granted: ConsentState {
    var state = ConsentState()
    state.grant(.transmission(.translation(.claude)))
    return state
  }

  private func request(
    includesKeyPhrases: Bool = true, kind: TranslationRequest.Kind = .translate,
    target: TextLanguage = .japanese, tones: [TranslationTone] = [.natural, .polite]
  ) -> TranslationRequest {
    TranslationRequest(
      source: "Let me take a look at your draft. There is no rush.", sourceLanguage: .english,
      targetLanguage: target, tones: tones, kind: kind,
      includesKeyPhrases: includesKeyPhrases)
  }

  private func marker(_ id: String) -> String { "@@\(Self.nonce):\(id)" }

  private static let takeALook =
    #"{"phrase":"take a look at","frequent":true,"pronunciation":"/teɪk ə lʊk æt/","meanings":[{"pos":"idiom","text":"〜を見る、〜に目を通す"},{"pos":"idiom","text":"〜を調べる"}],"example":{"text":"Let me take a look at your draft.","translation":"あなたの下書きを見てみます。"},"synonyms":["check","review","look over"]}"#
  private static let rush =
    #"{"phrase":"rush","frequent":true,"pronunciation":"/rʌʃ/","meanings":[{"pos":"noun","text":"急ぎ"},{"pos":"verb","text":"急ぐ"}],"synonyms":["hurry"]}"#

  private func response(phrases: [String]?) -> String {
    var text =
      "\(marker("natural"))\n下書きを見てみますね。急がなくて大丈夫です。\n"
      + "\(marker("polite"))\n下書きを拝見します。お急ぎにならなくて結構です。\n"
      + "\(marker("note"))\nていねいは目上向けです。\n"
    if let phrases {
      text += "\(marker("phrases"))\n" + phrases.joined(separator: "\n") + "\n"
    }
    return text
  }

  private func translate(
    _ request: TranslationRequest, steps: [StubAIStreamingProvider.Step]
  ) async -> (events: [TranslationEvent], stub: StubAIStreamingProvider) {
    let stub = StubAIStreamingProvider(steps: steps)
    let router = TranslationRouter(sender: AIStreamingSender(provider: stub), builder: builder)
    var events: [TranslationEvent] = []
    for await event in router.translate(
      request, consent: { granted }, budget: nil, sensitivity: { allowed })
    {
      events.append(event)
    }
    return (events, stub)
  }

  private func finished(_ events: [TranslationEvent]) -> TranslationResult? {
    if case .finished(let result) = events.last { result } else { nil }
  }

  // MARK: 解析

  @Test("TRN-15: 訳案と同じ1回の応答で届いたキーフレーズを、語・頻出・発音・品詞ごとの意味・例文・類語に分けて返す")
  func parsesKeyPhrases() async throws {
    let (events, stub) = await translate(
      request(),
      steps: [
        .event(.text(response(phrases: [Self.takeALook, Self.rush]))),
        .event(.finished(nil)),
      ])
    #expect(stub.callCount == 1)
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(
      result.keyPhrases == [
        TranslationKeyPhrase(
          phrase: "take a look at", isFrequent: true, pronunciation: "/teɪk ə lʊk æt/",
          meanings: [
            .init(partOfSpeech: .idiom, text: "〜を見る、〜に目を通す"),
            .init(partOfSpeech: .idiom, text: "〜を調べる"),
          ],
          example: .init(
            sentence: "Let me take a look at your draft.", translation: "あなたの下書きを見てみます。"),
          synonyms: ["check", "review", "look over"]),
        TranslationKeyPhrase(
          phrase: "rush", isFrequent: true, pronunciation: "/rʌʃ/",
          meanings: [
            .init(partOfSpeech: .noun, text: "急ぎ"), .init(partOfSpeech: .verb, text: "急ぐ"),
          ],
          synonyms: ["hurry"]),
      ])
  }

  @Test("TRN-15: キーフレーズの区切りが空・ない応答でも、訳案はそのまま使う（0個）")
  func acceptsNoKeyPhrases() async throws {
    for phrases in [[String]?.none, .some([])] {
      let (events, _) = await translate(
        request(), steps: [.event(.text(response(phrases: phrases))), .event(.finished(nil))])
      let result = try #require(finished(events))
      #expect(result.candidates.count == 2)
      #expect(result.keyPhrases.isEmpty)
    }
  }

  @Test(
    "TRN-15: 壊れた行（JSON でない・必須の項目がない・長すぎる語や意味）は、その語だけを捨て、訳案と残りの語は使う",
    arguments: [
      "これは JSON ではありません",
      #"{"phrase":"broken","meanings":[{"pos":"noun","text":"壊れ"#,
      #"{"phrase":"no meaning","meanings":[]}"#,
      #"{"meanings":[{"pos":"noun","text":"語がない"}]}"#,
      #"{"phrase":"\#(String(repeating: "x", count: 61))","meanings":[{"pos":"noun","text":"長い"}]}"#,
      #"{"phrase":"long meaning","meanings":[{"pos":"noun","text":"\#(String(repeating: "あ", count: 81))"}]}"#,
      #"{"phrase":"two\nlines","meanings":[{"pos":"noun","text":"改行"}]}"#,
      #"{"phrase":"wrong type","frequent":"yes","meanings":[{"pos":"noun","text":"型が違う"}]}"#,
    ])
  func dropsBrokenLine(line: String) async throws {
    let (events, _) = await translate(
      request(),
      steps: [.event(.text(response(phrases: [line, Self.rush]))), .event(.finished(nil))])
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(result.keyPhrases.map(\.phrase) == ["rush"])
  }

  @Test("TRN-15: 任意の項目（発音・例文・類語）が長すぎる・欠けているときは、その項目だけを捨てる。知らない品詞は「その他」")
  func dropsOptionalFields() {
    let long = String(repeating: "x", count: 201)
    let line =
      #"{"phrase":"look","pronunciation":"\#(String(repeating: "/", count: 81))","meanings":[{"pos":"particle","text":"見る"}],"example":{"text":"\#(long)","translation":"訳"},"synonyms":["see","\#(String(repeating: "y", count: 41))","Look","see"]}"#
    let phrases = TranslationKeyPhraseParser.parse(line)
    #expect(
      phrases == [
        TranslationKeyPhrase(
          phrase: "look", meanings: [.init(partOfSpeech: .other, text: "見る")], synonyms: ["see"])
      ])
  }

  @Test("TRN-15: 上限を超える数のキーフレーズ・意味・類語は、先頭から上限までにする。同じ語は1つにする")
  func capsCounts() {
    let meanings = (1...5).map { #"{"pos":"noun","text":"意味\#($0)"}"# }.joined(separator: ",")
    let synonyms = (1...8).map { #""syn\#($0)""# }.joined(separator: ",")
    let lines =
      [#"{"phrase":"word0","meanings":[\#(meanings)],"synonyms":[\#(synonyms)]}"#]
      + [#"{"phrase":"WORD0","meanings":[{"pos":"noun","text":"重複"}]}"#]
      + (1...7).map { #"{"phrase":"word\#($0)","meanings":[{"pos":"noun","text":"意味"}]}"# }
    let phrases = TranslationKeyPhraseParser.parse(lines.joined(separator: "\n"))
    #expect(phrases.count == TranslationKeyPhraseLimits.maxPhrases)
    #expect(phrases.map(\.phrase) == ["word0", "word1", "word2", "word3", "word4"])
    #expect(phrases[0].meanings.count == TranslationKeyPhraseLimits.maxMeanings)
    #expect(phrases[0].synonyms.count == TranslationKeyPhraseLimits.maxSynonyms)
  }

  @Test("TRN-15: キーフレーズの区切りが重複しても訳案は使い、キーフレーズだけを使わない")
  func duplicateKeyPhraseSection() async throws {
    let text = response(phrases: [Self.rush]) + "\(marker("phrases"))\n\(Self.takeALook)\n"
    let (events, _) = await translate(
      request(), steps: [.event(.text(text)), .event(.finished(nil))])
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(result.keyPhrases.isEmpty)
  }

  @Test("TRN-15: キーフレーズの途中で打ち切られても、訳案と読めたキーフレーズを使う。訳案の途中なら失敗のまま")
  func salvagesTruncationInKeyPhrases() async throws {
    let usage = TokenUsage(inputTokens: 100, outputTokens: 2_000)
    let truncatedInPhrases =
      response(phrases: [Self.rush]) + #"{"phrase":"take a look at","meanings":[{"pos":"id"#
    let (events, _) = await translate(
      request(),
      steps: [
        .event(.text(truncatedInPhrases)), .event(.usage(usage)), .event(.failed(.truncated)),
      ])
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(result.keyPhrases.map(\.phrase) == ["rush"])
    #expect(result.usage == usage)

    let truncatedInCandidates = "\(marker("natural"))\n下書きを見て"
    let (failed, _) = await translate(
      request(), steps: [.event(.text(truncatedInCandidates)), .event(.failed(.truncated))])
    #expect(failed.last == .failed(.stream(.truncated)))
  }

  @Test(
    "TRN-15: キーフレーズの区切りの行（その書き始め）で打ち切られても、訳案はそろっているので使う",
    arguments: ["@@N1:phrases", "@@N1:ph", "@@", "  @@N1:phrases  "])
  func salvagesTruncationAtKeyPhraseMarker(tail: String) async throws {
    let (events, _) = await translate(
      request(), steps: [.event(.text(response(phrases: nil) + tail)), .event(.failed(.truncated))])
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(result.note == "ていねいは目上向けです。")
    #expect(result.keyPhrases.isEmpty)
  }

  @Test("TRN-15: 訳案・解説がそろう前に区切りの行の書き始めで打ち切られたら、失敗のまま")
  func truncationAtMarkerBeforeCandidatesFails() async {
    let text = "\(marker("natural"))\n下書きを見てみますね。\n@@N1:"
    let (events, _) = await translate(
      request(), steps: [.event(.text(text)), .event(.failed(.truncated))])
    #expect(events.last == .failed(.stream(.truncated)))
  }

  @Test("TRN-15: 訳案の区切りの行だけを書き忘れ、キーフレーズの途中で打ち切られた応答は補う。最後に訳案の区切りがあれば補わない")
  func recoversMissingMarkerInTruncation() async throws {
    let text = "下書きを見てみますね。\n\(marker("note"))\n解説\n\(marker("phrases"))\n\(Self.rush)\n"
    let (events, _) = await translate(
      request(tones: [.natural]), steps: [.event(.text(text)), .event(.failed(.truncated))])
    let result = try #require(finished(events))
    #expect(result.candidates == [.init(tone: .natural, text: "下書きを見てみますね。")])
    #expect(result.keyPhrases.map(\.phrase) == ["rush"])

    let (failed, _) = await translate(
      request(tones: [.natural]),
      steps: [.event(.text(text + marker("natural"))), .event(.failed(.truncated))])
    #expect(failed.last == .failed(.validation(.malformed)))
  }

  @Test("TRN-15: 途中経過（partial）にはキーフレーズの本文を訳案・解説として出さない")
  func partialExcludesKeyPhrases() async {
    let text = response(phrases: [Self.takeALook, Self.rush])
    let chunks = stride(from: 0, to: text.count, by: 9).map { start -> String in
      let from = text.index(text.startIndex, offsetBy: start)
      let to = text.index(from, offsetBy: 9, limitedBy: text.endIndex) ?? text.endIndex
      return String(text[from..<to])
    }
    let (events, _) = await translate(
      request(),
      steps: chunks.flatMap { [.event(.text($0)), .wait(.milliseconds(2))] } + [
        .event(.finished(nil))
      ])
    for event in events {
      guard case .partial(let draft) = event else { continue }
      #expect(!(draft.note ?? "").contains("phrase"))
      #expect(draft.candidates.allSatisfy { !$0.text.contains("phrase") })
    }
    #expect(finished(events)?.keyPhrases.count == 2)
  }

  @Test("TRN-15: 求めていないときは、応答にキーフレーズの区切りがあっても使わない")
  func ignoresUnrequestedKeyPhrases() async throws {
    let (events, _) = await translate(
      request(includesKeyPhrases: false),
      steps: [.event(.text(response(phrases: [Self.rush]))), .event(.finished(nil))])
    let result = try #require(finished(events))
    #expect(result.candidates.count == 2)
    #expect(result.keyPhrases.isEmpty)
  }

  // MARK: 要求

  @Test("TRN-15: 求めるときだけ、プロンプトにキーフレーズの区切りと書き方を足し、応答の上限をその分増やす")
  func promptAndMaxTokens() {
    let with = builder.messages(request())
    let without = builder.messages(request(includesKeyPhrases: false))
    #expect(with.0.system.contains("@@N1:natural\n@@N1:polite\n@@N1:note\n@@N1:phrases"))
    #expect(with.0.system.contains("\"phrase\""))
    #expect(!without.0.system.contains("@@N1:phrases"))
    #expect(!without.0.system.contains("\"phrase\""))
    #expect(
      with.0.maxTokens
        == (without.0.maxTokens ?? 0) + TranslationKeyPhraseLimits.outputTokenAllowance)
    // 長い原文で訳案の分が上限に達していても、キーフレーズの分は上乗せする
    let long = TranslationRequest(
      source: String(repeating: "a", count: 5_000), sourceLanguage: .english,
      targetLanguage: .japanese, includesKeyPhrases: true)
    #expect(
      TranslationPromptBuilder.maxTokens(for: long)
        == 8_192 + TranslationPromptBuilder.noteTokenAllowance
        + TranslationKeyPhraseLimits.outputTokenAllowance)
  }

  @Test("TRN-15: 訳す先が日本語なら原文から、そうでなければ訳案から語を選ばせる。意味は日本語で書かせる")
  func choosesPhraseSource() {
    let toJapanese = builder.build(request(target: .japanese)).system
    #expect(toJapanese.contains("原文の中から、覚えておくとよい語"))
    let fromJapanese = builder.build(
      TranslationRequest(
        source: "急がなくて大丈夫です。", sourceLanguage: .japanese, targetLanguage: .english,
        includesKeyPhrases: true)
    ).system
    #expect(fromJapanese.contains("最初のトーンの訳案の中から、覚えておくとよい語"))
    #expect(fromJapanese.contains("日本語の意味"))
  }

  @Test("TRN-15: 追い調整・戻し訳ではキーフレーズを求めない（原文が変わらないため）")
  func onlyTranslateRequestsKeyPhrases() {
    let candidate = TranslationCandidate(tone: .natural, text: "下書きを見てみますね。")
    for kind in [
      TranslationRequest.Kind.adjust(previous: [candidate], adjustment: .shorter),
      .backTranslate(candidate),
    ] {
      let request = request(kind: kind)
      #expect(!request.includesKeyPhrases)
      #expect(!builder.build(request).system.contains("@@N1:phrases"))
    }
  }

  @Test("TRN-11: キーフレーズの文字列表現に本文を出さない")
  func redactsKeyPhrases() throws {
    let phrase = try #require(TranslationKeyPhraseParser.parse(Self.takeALook).first)
    let result = TranslationResult(
      candidates: [], note: nil, backTranslation: nil, keyPhrases: [phrase], usage: nil)
    let outputs = [
      String(describing: phrase), String(reflecting: phrase),
      "\(Mirror(reflecting: phrase).children.map(\.value))", String(describing: result),
      String(describing: phrase.meanings), String(describing: phrase.example),
    ]
    for output in outputs {
      #expect(!output.contains("take a look"))
      #expect(!output.contains("下書き"))
      #expect(!output.contains("見る"))
    }
  }
}
