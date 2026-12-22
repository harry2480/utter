import Foundation
import Testing
import UtterAI
import UtterPersistence
import UtterText

@testable import UtteriOSKit

/// 翻訳タブの入力画面の入口（iTRN-12 文体を調整）。送信は Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationScreenEntryTests {
  private let sender = StubTranslationScreenSender()
  private let copied = CopiedTexts()

  private static func result(_ text: String, note: String? = nil) -> TranslationResult {
    TranslationResult(
      candidates: [TranslationCandidate(tone: .natural, text: text)], note: note,
      backTranslation: nil, usage: nil)
  }

  private func model(detected: DetectedLanguage = .language(.english)) -> TranslationScreenModel {
    let copied = copied
    return TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(detected),
      dictionaryTerms: { [] }, copy: { copied.texts.append($0) })
  }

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
}
