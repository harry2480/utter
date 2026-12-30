import Testing
import UtterCore
import UtterText

@testable import UtterAI

struct RefinementRequestPreparerTests {
  private let slackBundleID = "com.tinyspeck.slackmacgap"

  private func makeDictionary() throws -> UserDictionary {
    try UserDictionary(
      terms: [DictionaryTerm("SwiftUI"), DictionaryTerm("Xcode"), DictionaryTerm("SwiftUI")],
      rules: [ReplacementRule(pattern: "すいふとゆーあい", replacement: "SwiftUI")])
  }

  private func makePreparer(
    overrides: [String: RefinementStyle] = [:]
  ) throws -> RefinementRequestPreparer {
    RefinementRequestPreparer(
      dictionary: try makeDictionary(), styleResolver: AppStyleResolver(overrides: overrides))
  }

  @Test(
    "TXT-03, AC-07: 置換後の本文と辞書語がプロバイダーに届く",
    arguments: [RefinementMode.natural, .structured])
  func providerReceivesReplacedTextAndTerms(_ mode: RefinementMode) async throws {
    let request = try makePreparer().prepare(
      transcript: "えーとすいふとゆーあいで作ります", mode: mode, frontmostBundleID: slackBundleID)
    let stub = StubAIProvider(behavior: .echo)
    let router = try RefinementRouter(provider: stub)

    _ = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    let received = try #require(await stub.receivedRequests.first)
    #expect(received.text == "えーとSwiftUIで作ります")
    #expect(received.mode == mode)
    #expect(received.style == .concise)
    #expect(received.dictionaryTerms == ["SwiftUI", "Xcode"])
  }

  @Test("TXT-03: 読みのある辞書語は読みも渡す（Raw を含む。同じ表記は先の語の読み）", arguments: RefinementMode.allCases)
  func passesReadingsOfTerms(_ mode: RefinementMode) throws {
    let dictionary = try UserDictionary(terms: [
      DictionaryTerm("畔崎", reading: "くろさき"), DictionaryTerm("utter"),
      DictionaryTerm("畔崎", reading: "あぜさき"),
    ])

    let request = RefinementRequestPreparer(dictionary: dictionary)
      .prepare(transcript: "黒崎さん", mode: mode)

    #expect(request.dictionaryTerms == ["畔崎", "utter"])
    #expect(request.termReadings == ["畔崎": "くろさき"])
  }

  @Test("TXT-06: カタカナの製品名は整形の前に正式な表記にし、Raw と置換ルールの結果は変えない")
  func convertsProductNames() throws {
    let transcript = "クラウドフレアとバーセル"
    let preparer = RefinementRequestPreparer(dictionary: nil)
    #expect(preparer.prepare(transcript: transcript, mode: .natural).text == "CloudflareとVercel")
    #expect(preparer.prepare(transcript: transcript, mode: .raw).text == transcript)

    let dictionary = try UserDictionary(
      rules: [ReplacementRule(pattern: "うちの基盤", replacement: "クラウドフレア")])
    #expect(
      RefinementRequestPreparer(dictionary: dictionary)
        .prepare(transcript: "うちの基盤とバーセル", mode: .natural).text == "クラウドフレアとVercel")
  }

  @Test(
    "TXT-05, TXT-06: 製品名を直しても、隣の普通の語を記号にせず、保護対象にもしない",
    arguments: [
      ("今日はノーション どっと疲れた", "今日はNotion どっと疲れた"),
      ("スラック プラス ノーションで月額いくら", "Slack プラス Notionで月額いくら"),
    ])
  func productNamesDoNotTriggerSymbols(_ spoken: String, _ expected: String) {
    let request = RefinementRequestPreparer(dictionary: nil)
      .prepare(transcript: spoken, mode: .natural)
    #expect(request.text == expected)
    #expect(request.protectedTerms.isEmpty)
  }

  @Test("TXT-03, TXT-06: 製品名の変換は、辞書の読みと、記号の変換のオフに従う")
  func productNamesFollowDictionaryAndSettings() throws {
    let dictionary = try UserDictionary(terms: [DictionaryTerm("馬瀬る", reading: "ばーせる")])
    #expect(
      RefinementRequestPreparer(dictionary: dictionary)
        .prepare(transcript: "バーセルとスラック", mode: .natural).text == "バーセルとSlack")
    var settings = SpokenSymbolSettings()
    settings.isEnabled = false
    #expect(
      RefinementRequestPreparer(dictionary: nil, spokenSymbols: settings)
        .prepare(transcript: "バーセル", mode: .natural).text == "バーセル")
  }

  @Test("CTX-02, AC-07: 利用者のアプリ別上書きが既定の対応表に優先する")
  func overrideTakesPrecedence() throws {
    let preparer = try makePreparer(overrides: [slackBundleID: .polite])

    let request = preparer.prepare(
      transcript: "了解です", mode: .natural, frontmostBundleID: slackBundleID)

    #expect(request.style == .polite)
  }

  @Test("CTX-01: 前面アプリを特定できなければ standard", arguments: [nil, "", "com.example.unknown"])
  func unknownAppIsStandard(_ bundleID: String?) throws {
    let request = try makePreparer().prepare(
      transcript: "了解です", mode: .natural, frontmostBundleID: bundleID)

    #expect(request.style == .standard)
  }

  @Test("CTX-03: bundle ID はリクエストに含めず、スタイル区分だけを渡す")
  func bundleIDIsNotIncluded() throws {
    let request = try makePreparer().prepare(
      transcript: "了解です", mode: .structured, frontmostBundleID: slackBundleID)

    // 格納項目が本文・モード・スタイル・辞書語だけであることは RefinementRequestTests のサイズ検査で確認している。
    #expect(
      request
        == RefinementRequest(
          text: "了解です", mode: .structured, style: .concise, dictionaryTerms: ["SwiftUI", "Xcode"]))
  }

  @Test("TXT-01: Raw モードは置換ルールを適用せず STT 結果をそのまま使う")
  func rawModeKeepsTranscript() async throws {
    let request = try makePreparer().prepare(
      transcript: "えーとすいふとゆーあいで作ります", mode: .raw, frontmostBundleID: slackBundleID)
    let stub = StubAIProvider(behavior: .echo)
    let router = try RefinementRouter(provider: stub)

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(request.text == "えーとすいふとゆーあいで作ります")
    #expect(outcome == RefinementOutcome(text: "えーとすいふとゆーあいで作ります", source: .raw))
    #expect(await stub.callCount == 0)
  }

  @Test("TXT-03: ローカルへの退避でも置換後の本文を使う")
  func localFallbackUsesReplacedText() async throws {
    let request = try makePreparer().prepare(
      transcript: "えーとすいふとゆーあいで作ります", mode: .natural, frontmostBundleID: nil)
    let stub = StubAIProvider(behavior: .fail(.networkUnavailable))
    let router = try RefinementRouter(provider: stub, localRefiner: LocalBasicRefiner())

    let outcome = try await router.refine(
      request, consent: { .refinementGranted() }, budget: nil, sensitivity: { .allowedInput })

    #expect(
      outcome
        == RefinementOutcome(
          text: "SwiftUIで作ります。",
          source: .localFallback(.providerFailed(.networkUnavailable))))
  }
}
