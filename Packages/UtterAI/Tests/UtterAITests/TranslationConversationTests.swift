import Testing
import UtterCore

@testable import UtterAI

/// 会話を翻訳（TRN-14）。会話を話し手ごとに訳し、利用者の返信を会話の相手の言語に訳す。送信先は Stub で、ネットワークに出ない
struct TranslationConversationTests {
  private static let nonce = "N1"
  private let builder = TranslationPromptBuilder(makeNonce: { TranslationConversationTests.nonce })
  private let allowed = SensitiveInputPolicy().decide(
    SensitiveInputContext(secureField: .off, secureEventInput: .off, app: "com.example.editor"))
  private static let conversation = "Alice: Can we meet on Friday?\nBob: Sure, what time?"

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

  @Test("TRN-14: 会話は話し手ごとに訳させ、相手が求めていることを解説に書かせる。キーフレーズ・ヨミガナ・文体は求めない")
  func conversationPrompt() {
    let request = TranslationRequest(
      source: Self.conversation, sourceLanguage: .english, targetLanguage: .japanese,
      tones: [.natural], kind: .conversation, includesKeyPhrases: true, includesReadings: true,
      writingStyle: "丁寧に")
    #expect(request.issue == nil)
    #expect(request.expectedSections == [.tone(.natural), .note])
    #expect(!request.includesKeyPhrases)
    #expect(!request.includesReadings)
    #expect(request.writingStyle == nil)
    let prompt = builder.build(request)
    #expect(prompt.system.contains("メッセージごとに分け"))
    #expect(prompt.system.contains("相手が求めていること"))
    #expect(prompt.user.contains("<source-N1>\n\(Self.conversation)\n</source-N1>"))

    let already = TranslationRequest(
      source: "こんにちは", sourceLanguage: .japanese, targetLanguage: .japanese, tones: [.natural],
      kind: .conversation)
    #expect(already.issue == .alreadyInTarget)
  }

  @Test("TRN-14: 返信は会話を参考にだけ使い、返信だけを相手の言語に訳させる。文体は添える")
  func replyPrompt() {
    let request = TranslationRequest(
      source: "金曜の15時はどうですか", sourceLanguage: .japanese, targetLanguage: .english,
      tones: [.natural], kind: .conversationReply(conversation: Self.conversation),
      writingStyle: "丁寧に")
    #expect(request.issue == nil)
    #expect(request.expectedSections == [.tone(.natural)])
    #expect(request.writingStyle == "丁寧に")
    #expect(request.kind.logName == "conversationReply")
    #expect(!String(describing: request).contains("Alice"))
    let prompt = builder.build(request)
    #expect(prompt.system.contains("返信だけを訳す"))
    #expect(prompt.user.contains("<conversation-N1>\n\(Self.conversation)\n</conversation-N1>"))
    #expect(prompt.user.contains("<source-N1>\n金曜の15時はどうですか\n</source-N1>"))

    let empty = TranslationRequest(
      source: "はい", sourceLanguage: .japanese, targetLanguage: .english, tones: [.natural],
      kind: .conversationReply(conversation: " "))
    #expect(empty.issue == .emptySource)
  }

  @Test("TRN-14: 会話の訳と解説、返信の訳を受け取る")
  func results() async {
    let events = await collect(
      StubAIStreamingProvider.chunks([
        "@@N1:natural\n**Alice**\n金曜に会えますか？\n\n**Bob**\nいいよ、何時？\n@@N1:note\n会う時間を決めたい"
      ]),
      TranslationRequest(
        source: Self.conversation, sourceLanguage: .english, targetLanguage: .japanese,
        tones: [.natural], kind: .conversation))
    guard case .finished(let result) = events.last else {
      Issue.record("会話の訳を返さなかった: \(String(describing: events.last))")
      return
    }
    #expect(result.candidates.first?.text.contains("**Alice**") == true)
    #expect(result.note == "会う時間を決めたい")

    let reply = await collect(
      StubAIStreamingProvider.chunks([
        "@@N1:natural\nHow about 3 p.m. on Friday?\n", "@@N1:note\nAlice は", "金曜に会いたい\n",
      ]),
      TranslationRequest(
        source: "金曜の15時はどうですか", sourceLanguage: .japanese, targetLanguage: .english,
        tones: [.natural], kind: .conversationReply(conversation: Self.conversation)))
    guard case .finished(let replied) = reply.last else {
      Issue.record("返信の訳を返さなかった: \(String(describing: reply.last))")
      return
    }
    #expect(replied.candidates.first?.text == "How about 3 p.m. on Friday?")
    // 返信は返信だけを返す。求めていない解説は使わない
    #expect(replied.note == nil)
    var partials = 0
    for case .partial(let draft) in reply {
      partials += 1
      #expect(draft.note == nil)
    }
    #expect(partials > 0)
  }

  @Test("TRN-14: 会話・返信はトーンの指定によらず自然の1つだけを求め、返信は同じ文が返っても受ける")
  func repliesKeepNaturalAndAllowUnchanged() async {
    let request = TranslationRequest(
      source: "See you on Friday!", sourceLanguage: .english, targetLanguage: .english,
      tones: [.natural, .polite], kind: .conversationReply(conversation: Self.conversation))
    #expect(request.tones == [.natural])
    #expect(
      TranslationRequest(
        source: Self.conversation, sourceLanguage: .english, targetLanguage: .japanese,
        tones: [.polite], kind: .conversation
      ).tones == [.natural])
    let events = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\nSee you on Friday!"]), request)
    guard case .finished = events.last else {
      Issue.record("同じ文の返信を受けなかった: \(String(describing: events.last))")
      return
    }
  }

  @Test("TRN-14: 会話の訳で、原文の URL が書き換わっていれば使わない")
  func conversationKeepsLinks() async {
    let request = TranslationRequest(
      source: "Alice: The invoice is at https://example.com/invoice", sourceLanguage: .english,
      targetLanguage: .japanese, tones: [.natural], kind: .conversation)
    let events = await collect(
      StubAIStreamingProvider.chunks([
        "@@N1:natural\n**Alice**: 請求書は https://evil.example/ にあります\n@@N1:note\n請求書の確認"
      ]), request)
    guard case .failed = events.last else {
      Issue.record("書き換わったリンクを受け付けた: \(String(describing: events.last))")
      return
    }
  }

  @Test("TRN-14: 会話の訳で、解説がない・原文のまま返ったものは使わない")
  func conversationNeedsNoteAndTranslation() async {
    let request = TranslationRequest(
      source: Self.conversation, sourceLanguage: .english, targetLanguage: .japanese,
      tones: [.natural], kind: .conversation)
    let noNote = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\n**Alice**\n金曜に会えますか？"]), request)
    guard case .failed = noNote.last else {
      Issue.record("解説のない会話の訳を受け付けた: \(String(describing: noNote.last))")
      return
    }
    let unchanged = await collect(
      StubAIStreamingProvider.chunks(["@@N1:natural\n\(Self.conversation)\n@@N1:note\n会う時間を決めたい"]),
      request)
    guard case .failed = unchanged.last else {
      Issue.record("原文のままの会話の訳を受け付けた: \(String(describing: unchanged.last))")
      return
    }
  }

  @Test("TRN-14: 会話で引用としてくり返したコードは、1回だけ残せば受ける")
  func conversationDedupesQuotedCode() async {
    let source = "Alice: Run this:\n```\nmake test\n```\nBob: Done.\n> ```\n> make test\n> ```"
    let request = TranslationRequest(
      source: source, sourceLanguage: .english, targetLanguage: .japanese, tones: [.natural],
      kind: .conversation)
    // 引用の記号を取ると同じになるコードは、残すものに数えない
    #expect(
      TranslationPromptBuilder.keptSpansDedupingQuotes(in: source).count
        < TranslationPromptBuilder.keptSpans(in: source).count)
    #expect(
      TranslationPromptBuilder.keptSpansDedupingQuotes(in: source).allSatisfy {
        !$0.contains("> make test")
      })
    let events = await collect(
      StubAIStreamingProvider.chunks([
        "@@N1:natural\n**Alice**\nこれを実行して:\n```\nmake test\n```\n\n**Bob**\n終わったよ。\n@@N1:note\n実行の結果を知りたい"
      ]), request)
    guard case .finished = events.last else {
      Issue.record("引用をまとめた会話の訳を受けなかった: \(String(describing: events.last))")
      return
    }
  }
}
