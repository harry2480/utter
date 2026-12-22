import Foundation
import Testing
import UtterAI
import UtterPersistence
import UtterText

@testable import UtteriOSKit

/// 翻訳タブの入力画面の入口（iTRN-11〜13）。送信と画像の読み取りは Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationScreenEntryTests {
  private let sender = StubTranslationScreenSender()
  private let copied = CopiedTexts()

  private static func result(_ text: String, note: String? = nil) -> TranslationResult {
    TranslationResult(
      candidates: [TranslationCandidate(tone: .natural, text: text)], note: note,
      backTranslation: nil, usage: nil)
  }

  private func model(
    detected: DetectedLanguage = .language(.english),
    imageReader: (any TranslationImageTextReading)? = nil
  ) -> TranslationScreenModel {
    let copied = copied
    return TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(detected),
      dictionaryTerms: { [] }, copy: { copied.texts.append($0) }, imageReader: imageReader)
  }

  // MARK: 共有から翻訳（iTRN-15）

  @Test("iTRN-15: 共有で受け取った文は入力欄に入れるだけで送らない。出していた結果は消す")
  func receivesSharedText() async {
    sender.events = { _ in [.finished(Self.result("こんにちは"))] }
    let model = model()
    model.input = "Hi"
    model.translate()
    await model.waitForSending()

    await model.receiveShared(.text("  Shared text \n"))

    #expect(sender.requests.count == 1)
    #expect(model.phase == .input)
    #expect(model.input == "Shared text")
    #expect(model.candidates.isEmpty)
    #expect(model.sharedArrival == 1)
    await model.receiveShared(.text("  "))
    #expect(model.sharedArrival == 1)
  }

  @Test("iTRN-15: 共有で受け取った画像は、文字を読み取って入力欄に入れるだけで送らない")
  func receivesSharedImageWithoutSending() async {
    let model = model(imageReader: StubImageTextReader(lines: ["Hello", "Thanks"]))

    await model.receiveShared(.image(Data([1, 2, 3])))

    #expect(sender.requests.isEmpty)
    #expect(model.phase == .input)
    #expect(model.input == "Hello\nThanks")
    #expect(model.imageReadState == .idle)
    #expect(model.sharedArrival == 1)
  }

  @Test("iTRN-15: 打ちかけの文があれば、共有で受け取った文・画像の文字を後ろに足す")
  func appendsSharedToDraft() async {
    let model = model(imageReader: StubImageTextReader(lines: ["Hello"]))
    model.input = "typing"

    await model.receiveShared(.text("Shared"))
    await model.receiveShared(.image(Data([1])))

    #expect(model.input == "typing\nShared\nHello")
    #expect(sender.requests.isEmpty)
  }

  @Test("iTRN-15: 長すぎて送れなかった文は、共有を受け取っても消さずに後ろに足す")
  func keepsTooLongSourceOnShared() async {
    let model = model()
    let long = String(repeating: "a", count: TranslationLimits.maxSourceCharacters + 1)
    model.input = long
    model.translate()
    await model.waitForSending()
    #expect(model.canEditInput)

    await model.receiveShared(.text("Shared"))

    #expect(model.phase == .input)
    #expect(model.input == long + "\nShared")
  }

  // MARK: 会話を翻訳（iTRN-13）

  @Test("iTRN-13: 会話を1回送り、相手が求めていることを解説として出す。言い直し・質問は出さない")
  func translatesConversation() async {
    sender.events = { _ in [.finished(Self.result("A: こんにちは", note: "返事を求めています。"))] }
    let model = model()
    model.input = "A: Hello\nB: Hi"

    model.translateConversation()
    await model.waitForSending()

    #expect(sender.requests.map(\.kind) == [.conversation])
    #expect(sender.requests.first?.tones == [.natural])
    #expect(sender.requests.first?.writingStyle == nil)
    #expect(model.resultKind == .conversation)
    #expect(model.note == "返事を求めています。")
    #expect(!model.canFollowUp)
  }

  @Test("iTRN-13: リンクは会話として訳さず、入力画面のまま理由を出す")
  func rejectsLinkAsConversation() async {
    let model = model()
    model.input = "https://example.com/page"

    model.translateConversation()
    await model.waitForSending()

    #expect(sender.requests.isEmpty)
    #expect(model.phase == .input)
    #expect(model.inputProblem == .linkAsConversation)
    // URL 翻訳で受け付けない長いリンクも会話として訳さない
    model.input = "https://example.com/" + String(repeating: "a", count: 240)
    model.translateConversation()
    #expect(sender.requests.isEmpty)
    #expect(model.inputProblem == .linkAsConversation)
    model.input = "A: Hello"
    model.translateConversation()
    await model.waitForSending()
    #expect(model.inputProblem == nil)
  }

  @Test("iTRN-13: 返信は会話を添えて会話の言語に訳し、文体は返信にだけ添える。訳はコピーできる")
  func repliesToConversation() async {
    sender.events = { request in
      if case .conversationReply = request.kind { return [.finished(Self.result("Sounds good."))] }
      return [.finished(Self.result("A: こんにちは"))]
    }
    let model = model()
    model.setWritingStylesEnabled(true)
    model.isCustomInstructionOpen = true
    model.customInstruction = "簡潔に"
    model.input = "A: Hello"
    model.translateConversation()
    await model.waitForSending()

    model.replyDraft = "いいですね"
    #expect(model.canReply)
    model.replyToConversation()
    await model.waitForSending()

    #expect(sender.requests.count == 2)
    let reply = sender.requests.last
    #expect(reply?.kind == .conversationReply(conversation: "A: Hello"))
    #expect(reply?.source == "いいですね")
    #expect(reply?.targetLanguage == .english)
    #expect(reply?.writingStyle == "簡潔に")
    #expect(sender.requests.first?.writingStyle == nil)
    #expect(model.conversationReply?.text == "Sounds good.")
    model.copyConversationReply()
    #expect(copied.texts == ["Sounds good."])
    #expect(model.conversationReply?.isCopied == true)
  }

  @Test("iTRN-13: 返信の訳を得られなければ理由を出し、会話の訳は残す")
  func replyFailureKeepsConversation() async {
    sender.events = { request in
      if case .conversationReply = request.kind { return [.finished(Self.result(" "))] }
      return [.finished(Self.result("A: こんにちは"))]
    }
    let model = model()
    model.input = "A: Hello"
    model.translateConversation()
    await model.waitForSending()
    model.replyDraft = "はい"

    model.replyToConversation()
    await model.waitForSending()

    #expect(model.conversationReply?.problem == .failed)
    #expect(model.selectedCandidate?.text == "A: こんにちは")
  }

  // MARK: 文体を調整（iTRN-12）

  @Test("iTRN-12: 選んだ文体を訳す・言い直すときに添え、設定に保存する。添削には添えない")
  func appliesWritingStyle() async {
    sender.events = { _ in [.finished(Self.result("Thanks."))] }
    let model = model(detected: .language(.japanese))
    let style = TranslationWritingStyle.builtIns.first { !$0.japaneseOnly }!
    model.setWritingStylesEnabled(true)
    model.selectWritingStyle(style.id)
    model.input = "ありがとう"

    model.translate()
    await model.waitForSending()
    model.adjust(.shorter)
    await model.waitForSending()
    model.startNew()
    model.input = "ありがとう"
    model.proofread()
    await model.waitForSending()

    #expect(sender.requests.map(\.writingStyle) == [style.instruction, style.instruction, nil])
    #expect(sender.storedPreferences.writingStyles.isEnabled)
    #expect(sender.storedPreferences.writingStyles.selectedID == style.id)
  }

  @Test("iTRN-12: 日本語のときだけ使う文体は、訳す先が日本語でなければ添えない")
  func japaneseOnlyStyleNeedsJapaneseTarget() async {
    sender.events = { _ in [.finished(Self.result("Thanks."))] }
    let model = model(detected: .language(.japanese))
    guard let style = TranslationWritingStyle.builtIns.first(where: \.japaneseOnly) else {
      Issue.record("日本語だけの組み込みの文体がない")
      return
    }
    model.setWritingStylesEnabled(true)
    model.selectWritingStyle(style.id)
    model.input = "ありがとう"

    model.translate()
    await model.waitForSending()

    #expect(sender.requests.first?.targetLanguage != .japanese)
    #expect(sender.requests.first?.writingStyle == nil)
  }

  @Test("iTRN-12: 独自の指示を保存すると独自のスタイルとして選ばれる。複製・削除・非表示ができる")
  func managesCustomStyles() {
    let model = model()
    model.setWritingStylesEnabled(true)
    model.isCustomInstructionOpen = true
    model.customInstruction = "  絵文字を使わない  "

    #expect(model.saveCustomInstruction())

    let saved = model.writingStyles.customStyles.first
    #expect(saved?.name == "絵文字を使わない")
    #expect(model.writingStyles.selectedID == saved?.id)
    #expect(model.customInstruction.isEmpty)
    #expect(model.duplicateWritingStyle(saved!.id))
    #expect(model.writingStyles.customStyles.map(\.name).contains("絵文字を使わないのコピー"))
    model.deleteWritingStyle(saved!.id)
    #expect(!model.writingStyles.customStyles.contains { $0.id == saved!.id })
    let builtIn = TranslationWritingStyle.builtIns[0].id
    model.setWritingStyleHidden(true, id: builtIn)
    #expect(model.writingStyles.isHidden(builtIn))
    #expect(sender.storedPreferences.writingStyles == model.writingStyles)
  }

  @Test("iTRN-12: 選んでいる文体をもう一度押すと外す。オフなら添えない")
  func togglesStyleSelection() {
    let model = model()
    let id = TranslationWritingStyle.builtIns[0].id
    model.selectWritingStyle(id)
    #expect(model.appliedWritingStyle == nil)
    model.setWritingStylesEnabled(true)
    #expect(
      model.appliedWritingStyle?.instruction == TranslationWritingStyle.builtIns[0].instruction)
    model.selectWritingStyle(id)
    #expect(model.appliedWritingStyle == nil)
  }

  @Test("iTRN-12: 上限を超えた独自の指示では送らず、「あたらしく翻訳」で独自の指示を外す")
  func customInstructionLimitAndReset() async {
    let model = model()
    model.setWritingStylesEnabled(true)
    model.input = "Thanks."
    model.isCustomInstructionOpen = true
    model.customInstruction = String(
      repeating: "a", count: TranslationWritingStyle.maxInstructionCharacters + 1)
    #expect(model.isCustomInstructionTooLong)
    #expect(!model.canTranslate)
    model.translate()
    #expect(model.phase == .input)
    #expect(sender.requests.isEmpty)
    // 添削は文体を使わないため、独自の指示が長くても送れる
    #expect(model.canProofread)

    model.customInstruction = "子ども向けに"
    sender.events = { _ in [.finished(Self.result("ありがとう"))] }
    model.translate()
    await model.waitForSending()
    #expect(sender.requests.last?.writingStyle == "子ども向けに")
    model.startNew()
    #expect(model.customInstruction.isEmpty)
    #expect(!model.isCustomInstructionOpen)
  }

  @Test("iTRN-10: リンクは添削しない")
  func doesNotProofreadLink() {
    let model = model()
    model.input = "https://example.com/article"
    #expect(!model.canProofread)
    model.proofread()
    #expect(model.phase == .input)
    #expect(sender.requests.isEmpty)
    // URL 翻訳で受け付けない長いリンクも添削しない
    model.input = "https://example.com/" + String(repeating: "a", count: 240)
    #expect(!model.canProofread)
  }

  @Test("iTRN-09: リンクだけの入力には文脈を添えない")
  func doesNotSendSituationWithLink() async {
    sender.events = { _ in [.finished(Self.result("記事"))] }
    let model = model()
    model.setSituation("上司へのメール")
    model.input = "https://example.com/article"
    model.translate()
    await model.waitForSending()
    #expect(sender.requests.first?.situation == nil)
  }

  // MARK: 画像を翻訳（iTRN-11）

  @Test("iTRN-11: 読み取った文字だけを1回送り、読み取った文と訳を組にする。画像そのものは送らない")
  func translatesImage() async {
    sender.events = { _ in [.finished(Self.result("こんにちは\nありがとう"))] }
    let reader = StubImageTextReader(lines: [" Hello ", "", "Thanks"])
    let model = model(imageReader: reader)

    await model.translateImage(Data([1, 2, 3]))
    await model.waitForSending()

    #expect(sender.requests.map(\.source) == ["Hello\nThanks"])
    #expect(sender.requests.first?.tones == [.natural])
    #expect(sender.requests.first?.writingStyle == nil)
    #expect(model.resultKind == .image)
    #expect(model.imagePairs.map(\.source) == ["Hello\nThanks"])
    #expect(model.imagePairs.map(\.translation) == ["こんにちは\nありがとう"])
    model.copyAllImageTranslation()
    #expect(copied.texts == ["こんにちは\nありがとう"])
  }

  @Test("iTRN-11: 画像の訳のあとで訳す先を変えると、読み取った文字をその言語で送り直す")
  func imageRetranslatesOnTargetChange() async {
    sender.events = { _ in [.finished(Self.result("こんにちは"))] }
    let model = model(imageReader: StubImageTextReader(lines: ["Hello"]))
    await model.translateImage(Data([1]))
    await model.waitForSending()
    model.chooseTarget(.korean)
    await model.waitForSending()
    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.targetLanguage == .korean)
    #expect(model.resultKind == .image)
  }

  @Test("iTRN-11: 打ちかけの文・会話の入力があるときは、読み取った文字を後ろに足すだけで送らない")
  func appendsReadTextToDraft() async {
    let model = model(imageReader: StubImageTextReader(lines: ["Hello"]))
    model.input = "メモ"
    await model.translateImage(Data([1]))
    #expect(model.input == "メモ\nHello")
    #expect(model.phase == .input)

    model.input = ""
    model.isConversationComposing = true
    await model.translateImage(Data([1]))
    #expect(model.input == "Hello")
    #expect(model.phase == .input)
    #expect(sender.requests.isEmpty)
    #expect(model.imageReadState == .idle)
  }

  @Test("iTRN-11: 大きすぎる・読めない・文字のない画像は送らずに理由を出す")
  func rejectsUnreadableImages() async {
    let model = model(imageReader: StubImageTextReader(lines: []))
    await model.translateImage(Data(count: TranslationImageReadState.maxBytes + 1))
    #expect(model.imageReadState == .problem(.tooLarge))

    await model.translateImage(Data([1]))
    #expect(model.imageReadState == .problem(.noText))

    let failing = self.model(imageReader: StubImageTextReader(lines: nil))
    await failing.translateImage(Data([1]))
    #expect(failing.imageReadState == .problem(.unreadable))
    #expect(sender.requests.isEmpty)
  }

  @Test("iTRN-11: 送れなかったときは、読み取った文字を入力欄に残して入力に戻れる")
  func keepsReadTextWhenUnavailable() async {
    sender.unavailable = .consentNotGranted
    let model = model(imageReader: StubImageTextReader(lines: ["Hello"]))

    await model.translateImage(Data([1]))
    await model.waitForSending()

    #expect(model.phase == .problem(.consentNotGranted))
    #expect(model.canEditInput)
    model.editInput()
    #expect(model.input == "Hello")
    #expect(model.phase == .input)
  }
}

/// 画像の中の文字の読み取りの Stub。`lines` が `nil` なら読めない画像として投げる
struct StubImageTextReader: TranslationImageTextReading {
  struct Unreadable: Error {}
  let lines: [String]?

  func readLines(in data: Data) async throws -> [String] {
    guard let lines else { throw Unreadable() }
    return lines
  }
}
