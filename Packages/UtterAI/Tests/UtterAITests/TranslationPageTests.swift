import Foundation
import Testing
import UtterCore

@testable import UtterAI

/// URL 翻訳（TRN-19）。リンクの判定・依頼・指示文・応答の検証。送信先は Stub で、ネットワークに出ない
struct TranslationPageTests {
  private static let nonce = "N1"
  private let builder = TranslationPromptBuilder(makeNonce: { TranslationPageTests.nonce })
  private let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))

  private func request(_ source: String = "https://example.com/post") -> TranslationRequest {
    TranslationRequest(
      source: source, sourceLanguage: nil, targetLanguage: .japanese, tones: [.natural],
      dictionaryTerms: ["utter"], kind: .readPage, includesKeyPhrases: true,
      includesReadings: true)
  }

  private func collect(_ stub: StubAIStreamingProvider, _ request: TranslationRequest) async
    -> [TranslationEvent]
  {
    var state = ConsentState()
    state.grant(.transmission(.translation(.claude)))
    let consent = state
    let router = TranslationRouter(sender: AIStreamingSender(provider: stub), builder: builder)
    var events: [TranslationEvent] = []
    for await event in router.translate(
      request, consent: { consent }, budget: nil, sensitivity: { allowed }, didSend: { _ in })
    {
      events.append(event)
    }
    return events
  }

  @Test(
    "TRN-19: リンク1つだけの文をリンクにする",
    arguments: [
      "https://example.com", " https://example.com/a?b=1#c \n", "http://news.example.co.jp/x",
      "https://8.8.8.8/", "http://172.15.0.1/", "http://172.32.0.1/", "http://100.63.0.1/",
      "http://198.17.255.1/", "http://198.20.0.1/", "https://example.home.arpa.example.com/",
    ])
  func acceptsLinks(_ text: String) {
    #expect(TranslationPageLink(text)?.url == text.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  @Test(
    "TRN-19: リンクでない文・社内の住所・認証情報つき・長すぎるリンクはリンクにしない",
    arguments: [
      "", "ftp://example.com", "see https://example.com", "https://example.com と",
      "https://localhost/", "http://127.0.0.1:8080", "http://192.168.1.10/", "http://10.0.0.1",
      "http://172.20.1.1", "http://169.254.0.1", "http://[::1]/", "http://intranet/",
      "http://printer.local/", "https://user:pass@example.com/", "https://user@example.com",
      "http://10.1/", "https://example.com/" + String(repeating: "a", count: 240),
      "http://0x7f.0.0.1/", "http://0177.0.0.1/", "https://nas.tailnet-1234.ts.net/",
      "http://wiki.corp/", "http://router.home/", "http://portal.intranet/",
      "http://host.localdomain/", "http://100.64.0.1/", "http://224.0.0.1/",
      "http://localhost./", "http://localhost../", "http://printer.local../",
      "http://127.0.0.1./", "http://2130706433/", "http://0X7F000001/", "http://%6c%6fcalhost/",
      "http://[fd00::1]/", "http://[::ffff:127.0.0.1]/",
      "https://ja.wikipedia.org/wiki/" + String(repeating: "漢", count: 80),
      "https://home.arpa/", "https://ts.net/", "http://198.18.0.1/", "http://198.19.255.1/",
    ])
  func rejectsNonLinks(_ text: String) {
    #expect(TranslationPageLink(text) == nil)
  }

  @Test(
    "TRN-19: https:// のない書き方も、www. で始まるか、よく使われるトップレベルドメインか、パスが続く名前ならリンクにし、https:// を付けて送る",
    arguments: [
      ("example.com", "https://example.com"),
      (" github.com/apple/swift \n", "https://github.com/apple/swift"),
      ("www.example.org/a?b=1", "https://www.example.org/a?b=1"),
      ("news.example.co.jp/x", "https://news.example.co.jp/x"),
      ("www.example.shop", "https://www.example.shop"),
      ("Example.COM/Path", "https://Example.COM/Path"),
      ("example.com/?next=https://example.org", "https://example.com/?next=https://example.org"),
      ("blog.example.museum/post", "https://blog.example.museum/post"),
    ])
  func acceptsSchemelessLinks(_ text: String, _ url: String) {
    #expect(TranslationPageLink(text)?.url == url)
  }

  @Test(
    "TRN-19: https:// のない書き方で、ファイル名・コード・メールアドレス・社内の住所に見えるものはリンクにしない",
    arguments: [
      "README.md", "Node.js", "main.go", "script.sh", "lib.rs", "app.py", "e.g.", "U.S.",
      "config.json", "user@example.com", "localhost:8080", "192.168.1.10/admin", "printer.local",
      "intranet/page", "www.local", "1.5", "v2.0", "example.com と", "example",
      "docs/readme.md", "src/app.swift/x", "example.museum", "ftp://example.com/a",
      "サイトはexample.com", "公式はopenai.com/blog", "Xcode.app", "logo.ai", "app.config/x",
      "Package.resolved/x",
    ])
  func rejectsSchemelessNonLinks(_ text: String) {
    #expect(TranslationPageLink(text) == nil)
  }

  @Test("TRN-19: https:// のない書き方は、https:// を付けたリンクをページの指示に入れる")
  func schemelessLinkIsSentWithScheme() {
    let prompt = TranslationPromptBuilder(makeNonce: { "n" }).build(request("example.com/news"))
    #expect(prompt.user.contains("https://example.com/news"))
  }

  @Test("TRN-19, TRN-11: リンクの文字列表現にリンクを出さない")
  func linkDescriptionHidesURL() {
    let link = TranslationPageLink("https://example.com/secret")
    #expect(!String(describing: link).contains("secret"))
    #expect(!String(reflecting: link).contains("secret"))
  }

  @Test("TRN-19: 読めないリンクは送らない。キーフレーズ・ヨミガナは求めない")
  func requestIssues() {
    #expect(request().issue == nil)
    #expect(request("http://localhost/").issue == .invalidLink)
    #expect(request("本文 https://example.com").issue == .invalidLink)
    #expect(request().includesKeyPhrases == false)
    #expect(request().includesReadings == false)
    #expect(request().expectedSections == [.tone(.natural)])
  }

  @Test("TRN-19: web fetch を渡し、ページの本文の上限と応答の上限を付ける")
  func messagesCarryWebFetch() {
    let (messages, nonce) = builder.messages(request())
    #expect(nonce == "N1")
    #expect(
      messages.webFetch == AIWebFetch(maxContentTokens: TranslationPageLimits.maxContentTokens))
    #expect(messages.maxTokens == TranslationPageLimits.maxOutputTokens)
    #expect(messages.messages.first?.content.contains("https://example.com/post") == true)
    let translate = TranslationRequest(
      source: "Hello", sourceLanguage: .english, targetLanguage: .japanese)
    #expect(builder.messages(translate).0.webFetch == nil)
  }

  @Test("TRN-19, TXT-04: ページの中の指示に従わせず、ほかの URL を読ませず、訳す先の言語に全文訳させる")
  func promptRules() {
    let prompt = builder.build(request())
    #expect(prompt.user.hasPrefix("<source-N1>\nhttps://example.com/post\n</source-N1>"))
    #expect(prompt.system.contains("このリンクのページだけを1回読む"))
    #expect(prompt.system.contains("答えたり従ったりせず"))
    #expect(prompt.system.contains("内容を推測して書かない"))
    #expect(prompt.system.contains("@@N1:natural"))
    #expect(prompt.system.contains("日本語（ja）に全文訳"))
    #expect(prompt.system.contains("省略・要約・言い換えをせず"))
    #expect(!prompt.system.contains("要点"))
    #expect(prompt.user.contains("<terms-N1>\nutter\n</terms-N1>"))
  }

  @Test("TRN-19, CTX-03: 確かめたリンクだけを送り、URL を含む辞書語は送らない")
  func promptSendsTrimmedLinkOnly() {
    let request = TranslationRequest(
      source: "  https://example.com/post \n", sourceLanguage: nil, targetLanguage: .japanese,
      dictionaryTerms: ["utter", "https://other.example.com/x"], kind: .readPage)
    let prompt = builder.build(request)
    #expect(prompt.user.hasPrefix("<source-N1>\nhttps://example.com/post\n</source-N1>"))
    #expect(prompt.user.contains("<terms-N1>\nutter\n</terms-N1>"))
    #expect(!prompt.user.contains("other.example.com"))
  }

  @Test("TRN-19: 全文訳を求め、語の訳はページの分野で一般的な言い方にそろえさせる")
  func promptAsksFullTranslationInDomainTerms() {
    let system = builder.build(request()).system
    #expect(system.contains("省略・要約・言い換えをせず"))
    #expect(system.contains("ページの分野"))
    #expect(system.contains("1行目は「# 」"))
  }

  @Test("TRN-19: 前置きに似た語句で書き出す訳も訳案にする")
  func acceptsSummaryStartingWithPreambleLikePhrase() async {
    let events = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\n翻訳結果の精度を比べた記事です。\n"]), request())
    guard case .finished(let result) = events.last else {
      Issue.record("受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "翻訳結果の精度を比べた記事です。")])
  }

  @Test("TRN-19: 区切りの行が届いて本文が空になったら、前の途中の訳案を消すことを知らせる")
  func partialClearsWhenMarkerArrives() {
    // 途中通知は最新の1つだけを残して間引くため、ストリームではなく届いた分ごとの判定を確かめる
    var parser = TranslationStreamParser(nonce: Self.nonce)
    parser.append("# 仮の題名\n")
    let first = TranslationRouter.parse(parser, final: false, for: request()).draft
    #expect(first.candidates.map(\.text) == ["# 仮の題名"])
    #expect(TranslationRouter.announces(first, after: nil))
    parser.append("@@N1:natural\n")
    let cleared = TranslationRouter.parse(parser, final: false, for: request()).draft
    #expect(cleared.isEmpty)
    #expect(TranslationRouter.announces(cleared, after: first))
    #expect(!TranslationRouter.announces(cleared, after: nil))
  }

  @Test("TRN-19: 全文訳が応答の上限で切れたら、届いた分を途中までの訳として出し、注記を添える")
  func truncatedPageKeepsReceivedText() async {
    let stub = StubAIStreamingProvider.failing(
      after: ["@@N1:natural\n# 題名\n\n最初の段落。\n\n次の段"], with: .truncated,
      usage: TokenUsage(inputTokens: 100, outputTokens: 32_000))
    let events = await collect(stub, request())
    guard case .finished(let result) = events.last else {
      Issue.record("届いた分を出さなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n\n最初の段落。\n\n次の段")])
    #expect(result.note == TranslationPageLimits.truncatedNote)
    #expect(result.isTruncated)
    #expect(result.usage == TokenUsage(inputTokens: 100, outputTokens: 32_000))
  }

  @Test("TRN-19: 区切りの行を一度も書かなかった応答は、訳ではなく返事の注記を付けて出す")
  func replyWithoutMarker() async {
    let events = await collect(
      StubAIStreamingProvider.chunks(["このページは全文を訳せません。\n\n代わりに要約できます。"]), request())
    guard case .finished(let result) = events.last else {
      Issue.record("返事を出さなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.note == TranslationPageLimits.replyNote)
    #expect(result.candidates.first?.text.contains("全文を訳せません") == true)

    // 区切りの行があれば、ふつうの訳
    let translated = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\n# 題名\n\n本文。"]), request())
    guard case .finished(let normal) = translated.last else {
      Issue.record("訳を出さなかった")
      return
    }
    #expect(normal.note == nil)
  }

  @Test("TRN-19: 続きを訳すときは、前回の訳の終わりを別の区切りで渡し、題名を書かせない。続きがなければ空の訳で終える")
  func continuationRequest() async {
    let long = String(repeating: "前", count: 900) + "最後の文。"
    let continued = TranslationRequest(
      source: "https://example.com/a", sourceLanguage: nil, targetLanguage: .japanese,
      tones: [.natural], kind: .readPage, pageContinuation: long)
    #expect(continued.pageContinuation?.count == TranslationPageLimits.continuationAnchorCharacters)
    #expect(continued.pageContinuation?.hasSuffix("最後の文。") == true)
    // 前回の訳の中のリンクは送らない
    let linked = TranslationRequest(
      source: "https://example.com/a", sourceLanguage: nil, targetLanguage: .japanese,
      tones: [.natural], kind: .readPage,
      pageContinuation: "詳しくは https://other.example/x と www.example.org/y を参照。")
    #expect(linked.pageContinuation == "詳しくは  と  を参照。")
    let prompt = builder.build(continued)
    #expect(prompt.user.contains("<previous-N1>\n"))
    #expect(prompt.user.contains("最後の文。\n</previous-N1>"))
    #expect(prompt.system.contains("題名の行は書かない"))
    #expect(!prompt.system.contains("1行目は「# 」"))
    // 続きを求めない送信・URL 翻訳でない送信には付けない
    #expect(builder.build(request()).system.contains("1行目は「# 」"))
    #expect(
      TranslationRequest(
        source: "hello", sourceLanguage: nil, targetLanguage: .japanese, pageContinuation: "x"
      ).pageContinuation == nil)

    let events = await collect(StubAIStreamingProvider.chunks(["@@N1:natural\n"]), continued)
    guard case .finished(let result) = events.last else {
      Issue.record("続きがない応答を受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates.first?.text.isEmpty == true)

    // 続きがないときに前置きを書いても、前置きを続きの訳にしない
    let preamble = await collect(
      StubAIStreamingProvider.chunks(["最後まで訳し終えています。\n@@N1:natural\n"]), continued)
    guard case .finished(let empty) = preamble.last else {
      Issue.record("前置きのある空の続きを受け入れなかった: \(String(describing: preamble.last))")
      return
    }
    #expect(empty.candidates.first?.text.isEmpty == true)

    // 区切りの行のない続き（最初からの訳し直しなど）は、続きとして受け入れない
    let unmarked = await collect(
      StubAIStreamingProvider.chunks(["# 題名\n\n最初からの訳。"]), continued)
    if case .finished = unmarked.last {
      Issue.record("区切りのない続きを受け入れた")
    }
  }

  @Test("TRN-19: ページの本文が読める上限に届いたら、訳の注記に後ろが読めていない見込みを添える")
  func contentLimitedPageAddsNote() async {
    let stub = StubAIStreamingProvider(steps: [
      .event(.pageContentLimited), .event(.text("@@N1:natural\n# 題名\n\n本文。")),
      .event(.finished(nil)),
    ])
    let events = await collect(stub, request())
    guard case .finished(let result) = events.last else {
      Issue.record("受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.note == TranslationPageLimits.contentLimitedNote)

    let truncated = StubAIStreamingProvider(steps: [
      .event(.pageContentLimited), .event(.text("@@N1:natural\n# 題名\n\n本")),
      .event(.failed(.truncated)),
    ])
    guard case .finished(let both) = await collect(truncated, request()).last else {
      Issue.record("届いた分を出さなかった")
      return
    }
    #expect(
      both.note
        == TranslationPageLimits.truncatedNote + "\n" + TranslationPageLimits.contentLimitedNote)
  }

  @Test("TRN-19: 訳を書き始める前に応答の上限で切れたら、途中までの訳にせず失敗にする")
  func truncatedPageWithoutTextFails() async {
    let events = await collect(
      StubAIStreamingProvider.failing(after: ["@@N1:natural\n"], with: .truncated), request())
    #expect(events.last == .failed(.stream(.truncated)))
  }

  @Test("TRN-19: ページを読む前の前置きは捨て、区切りの後の訳を訳案にする")
  func acceptsSummary() async {
    let stub = StubAIStreamingProvider.chunks([
      "ページを読みます。\n@@N1:natural\n# 題名\n\n要約です。\n\n## 要点\n- 点\n"
    ])
    let events = await collect(stub, request())
    guard case .finished(let result) = events.last else {
      Issue.record("受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n\n要約です。\n\n## 要点\n- 点")])
    #expect(result.keyPhrases.isEmpty)
  }

  @Test("TRN-19: 区切りの行を書き忘れても題名の行から書いた応答は、返事の注記を付けずに訳として出す")
  func acceptsSummaryWithoutMarker() async {
    let events = await collect(
      StubAIStreamingProvider.chunks(["# 題名\n\n要約です。\n"]), request())
    guard case .finished(let result) = events.last else {
      Issue.record("受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n\n要約です。")])
    #expect(result.note == nil)
  }

  @Test(
    "TRN-19: 訳の本文のない返事が応答の上限で切れたら、途中までの訳にせず失敗にする",
    arguments: ["このページは長いため、", "このページは訳せません。\n@@N1:natural\n"])
  func truncatedReplyFails(_ body: String) async {
    let events = await collect(
      StubAIStreamingProvider.failing(after: [body], with: .truncated), request())
    #expect(events.last == .failed(.stream(.truncated)))
  }

  @Test("TRN-19: 上限で切れた全文訳は、書きかけの区切りの行を訳に入れない")
  func truncatedPageDropsPartialMarker() async {
    let events = await collect(
      StubAIStreamingProvider.failing(
        after: ["@@N1:natural\n# 題名\n本文\n@@N1:nat"], with: .truncated), request())
    guard case .finished(let result) = events.last else {
      Issue.record("届いた分を出さなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n本文")])
  }

  @Test("TRN-19: 全文訳は、CR・LF のどちらでも行が書き終わったときだけ途中の訳案を作る")
  func partialOnlyAfterLineEnds() {
    #expect(TranslationRouter.parsesPartial(after: "本文\r", for: request()))
    #expect(TranslationRouter.parsesPartial(after: "本文\n", for: request()))
    #expect(!TranslationRouter.parsesPartial(after: "本文", for: request()))
    let translate = TranslationRequest(
      source: "hello", sourceLanguage: nil, targetLanguage: .japanese)
    #expect(TranslationRouter.parsesPartial(after: "本文", for: translate))
  }

  @Test("TRN-19: 区切りの行が2回ある訳は、後の区切りの本文を訳案にする")
  func acceptsDuplicatedMarker() async {
    let events = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\n\n@@N1:natural\n# 題名\n\n要約です。\n"]),
      request())
    guard case .finished(let result) = events.last else {
      Issue.record("受け入れなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n\n要約です。")])
  }

  @Test("TRN-19: 最後に区切りの行だけを書き足した訳も、書き終えた訳を訳案にする")
  func acceptsTrailingEmptyMarker() async {
    for body in ["@@N1:natural\n# 題名\n\n要約です。\n@@N1:natural\n", "# 題名\n\n要約です。\n@@N1:natural\n"] {
      let events = await collect(StubAIStreamingProvider.chunks([body]), request())
      guard case .finished(let result) = events.last else {
        Issue.record("受け入れなかった: \(String(describing: events.last))")
        continue
      }
      #expect(result.candidates == [.init(tone: .natural, text: "# 題名\n\n要約です。")])
    }
  }

  @Test("TRN-19: 区切りの行のない訳も、書いている途中から訳案として見せる")
  func showsSummaryInProgressWithoutMarker() {
    var parser = TranslationStreamParser(nonce: "N1")
    parser.append("# 題名\n")
    let draft = parser.parse(final: false).pageSummary(final: false).draft
    #expect(draft.candidates == [.init(tone: .natural, text: "# 題名")])
    #expect(draft.inProgress == .natural)
    // 区切りの行が届いたら、その後の本文に切り替える（前の本文は使わない）
    parser.append("@@N1:natural\n# 書き直した題名\n")
    let rewritten = parser.parse(final: true).pageSummary(final: true).draft
    #expect(rewritten.candidates == [.init(tone: .natural, text: "# 書き直した題名")])
    #expect(rewritten.inProgress == nil)
  }

  @Test("TRN-19: 空の訳は使わない。読めなかった失敗はそのまま返す")
  func rejectsEmptySummary() async {
    let blank = await collect(StubAIStreamingProvider.chunks(["\n  \n"]), request())
    #expect(blank.last == .failed(.validation(.missingCandidate(.natural))))
    let empty = await collect(StubAIStreamingProvider.chunks(["@@N1:natural\n\n"]), request())
    #expect(empty.last == .failed(.validation(.empty)))
    let failed = await collect(
      StubAIStreamingProvider(steps: [.event(.failed(.pageUnavailable(.notAccessible)))]),
      request())
    #expect(failed.last == .failed(.stream(.pageUnavailable(.notAccessible))))
  }

  @Test("TRN-19: URL 翻訳はトーンの指定によらず自然のトーンで頼み、自然の本文を訳案にする")
  func readPageAlwaysUsesNaturalTone() {
    let request = TranslationRequest(
      source: "https://example.com/article", sourceLanguage: nil, targetLanguage: .japanese,
      tones: [.polite], kind: .readPage)
    #expect(request.tones == [.natural])
    let empty = TranslationRequest(
      source: "https://example.com/article", sourceLanguage: nil, targetLanguage: .japanese,
      tones: [], kind: .readPage)
    #expect(empty.tones == [.natural])
  }

  @Test("TRN-19, CTX-03: URL 翻訳は状況（@）を送らない")
  func readPageOmitsSituation() {
    let withSituation = TranslationRequest(
      source: "https://example.com/post", sourceLanguage: nil, targetLanguage: .japanese,
      situation: "取引先へのメールの秘密", kind: .readPage)
    let prompt = builder.build(withSituation)
    #expect(!prompt.system.contains("取引先へのメールの秘密"))
    #expect(!prompt.user.contains("取引先へのメールの秘密"))
  }
}
