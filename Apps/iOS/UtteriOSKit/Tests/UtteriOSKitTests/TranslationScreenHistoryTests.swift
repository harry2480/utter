import Foundation
import Testing
import UtterAI
import UtterPersistence
import UtterText

@testable import UtteriOSKit

/// 翻訳の履歴と翻訳の設定（iTRN-14・16）。送信と履歴は Stub に置き換え、ネットワーク・ディスクに出ない
@MainActor
struct TranslationScreenHistoryTests {
  private let sender = StubTranslationScreenSender()
  private let history = StubTranslationHistory()
  private let copied = CopiedTexts()

  private func model(historyEnabled: Bool = true) -> TranslationScreenModel {
    history.isEnabled = historyEnabled
    let copied = copied
    return TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(.language(.english)),
      dictionaryTerms: { [] }, copy: { copied.texts.append($0) }, history: history)
  }

  private func translated(_ model: TranslationScreenModel) async {
    model.input = "Thanks."
    model.translate()
    await model.waitForSending()
  }

  @Test("iTRN-14: 訳し終えたら1件保存し、言い直し・続きの質問のたびに同じ件を保存し直す")
  func recordsSameEntry() async {
    sender.answers = ["くだけた言い方です。"]
    let model = model()

    await translated(model)
    model.adjust(.shorter)
    await model.waitForSending()
    model.ask("どんな場面で使う？")
    await model.waitForSending()

    #expect(history.recorded.count == 3)
    #expect(Set(history.recorded.map(\.id)).count == 1)
    let last = history.recorded.last
    #expect(last?.source == "Thanks.")
    #expect(last?.target == "ja")
    #expect(last?.candidates.first?.text == "ありがとう。")
    #expect(last?.followUps.map(\.answer) == ["くだけた言い方です。"])
  }

  @Test("iTRN-14: 設定で無効なら残さない。添削・会話は残さない")
  func skipsWhenDisabledOrNotTranslation() async {
    let disabled = model(historyEnabled: false)
    await translated(disabled)
    #expect(history.recorded.isEmpty)

    let model = model()
    model.input = "Thanks lot."
    model.proofread()
    await model.waitForSending()
    model.startNew()
    model.input = "A: Hello"
    model.translateConversation()
    await model.waitForSending()

    #expect(history.recorded.isEmpty)
  }

  @Test("iTRN-14: 履歴から開くと送らずに訳案を出し、コピーだけ使える（言い直し・訳し直しはしない）")
  func opensHistoryWithoutSending() async {
    let entry = TranslationHistoryEntry(
      createdAt: Date(), source: "Hello", sourceLanguage: "en", target: "ja",
      candidates: [.init(tone: "natural", text: "こんにちは"), .init(tone: "unknown", text: "x")],
      note: "挨拶です。", followUps: [.init(question: "Q", answer: "A")])
    history.stored = [entry]
    let model = model()

    await model.loadHistory()
    model.openHistory(model.historyEntries[0])
    model.chooseTarget(.english)
    await model.waitForSending()

    #expect(sender.requests.isEmpty)
    #expect(model.isHistoryEntry)
    #expect(model.phase == .finished)
    #expect(model.candidates.map(\.text) == ["こんにちは"])
    #expect(model.target == .japanese)
    #expect(model.followUps.map(\.answer) == ["A"])
    #expect(!model.canFollowUp)
    model.copySelected()
    #expect(copied.texts == ["こんにちは"])
    model.startNew()
    #expect(!model.isHistoryEntry)
  }

  @Test("iTRN-14: 一覧から1件・すべて消せる")
  func removesHistory() async {
    let first = TranslationHistoryEntry(
      createdAt: Date(), source: "a", sourceLanguage: nil, target: "ja",
      candidates: [.init(tone: "natural", text: "あ")], note: nil)
    let second = TranslationHistoryEntry(
      createdAt: Date(), source: "b", sourceLanguage: nil, target: "ja",
      candidates: [.init(tone: "natural", text: "い")], note: nil)
    history.stored = [first, second]
    let model = model()
    await model.loadHistory()

    await model.removeHistory(first.id)
    #expect(model.historyEntries.map(\.id) == [second.id])
    #expect(history.removed == [first.id])
    #expect(await model.removeAllHistory())
    #expect(model.historyEntries.isEmpty)
    #expect(history.removedAll)
    history.failsRemoveAll = true
    #expect(await !model.removeAllHistory())
  }

  @Test("iTRN-14: 入力の途中で履歴を開いても、あたらしく翻訳で打った文に戻る。訳す先は履歴の言語を残さない")
  func restoresDraftAfterHistory() async {
    let model = model()
    await translated(model)
    guard let entry = history.recorded.last else {
      Issue.record("履歴がない")
      return
    }
    model.startNew()
    model.input = "打ちかけの文"
    model.isConversationComposing = true
    model.chooseTarget(.korean)
    model.openHistory(entry)
    #expect(model.isHistoryEntry)
    model.startNew()
    #expect(model.input == "打ちかけの文")
    #expect(model.isConversationComposing)
    #expect(model.target == .korean)
    #expect(!model.isHistoryEntry)
    model.startNew()
    #expect(model.input.isEmpty)
  }

  @Test("iTRN-15: 履歴を開いている間に共有を受け取っても、打ちかけの文と文脈を残して後ろに足す")
  func sharedTextKeepsDraft() async throws {
    let model = model()
    await translated(model)
    let entry = try #require(history.recorded.last)
    model.startNew()
    model.input = "打ちかけの文"
    model.situation = "社外の人へ"
    model.openHistory(entry)

    await model.receiveShared(.text("Shared"))

    #expect(model.input == "打ちかけの文\nShared")
    #expect(model.situation == "社外の人へ")
  }

  @Test("iTRN-07・15: 共有した画像から読み取った文字の訳は履歴に残さない。入力欄を空にして打ち直した文は残す")
  func doesNotRecordSharedImageText() async throws {
    let model = TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(.language(.english)),
      dictionaryTerms: { [] }, copy: { _ in },
      imageReader: StubImageTextReader(lines: ["Hello"]), history: history)
    await model.receiveShared(.image(Data([1])))
    model.input += " there"
    model.translate()
    await model.waitForSending()
    #expect(model.phase == .finished)
    #expect(history.recorded.isEmpty)

    model.startNew()
    await model.receiveShared(.image(Data([1])))
    model.input = ""
    model.input = "Typed"
    model.translate()
    await model.waitForSending()
    #expect(history.recorded.map(\.source) == ["Typed"])
  }

  @Test("iTRN-16: 訳す先の既定を「原文の言語から決める」に戻せる")
  func clearsDefaultTarget() {
    let model = model()
    model.setDefaultTarget(.korean)
    model.setDefaultTarget(nil)

    #expect(model.defaultTarget == nil)
    #expect(sender.storedPreferences.lastTarget == nil)
    #expect(model.target.rawValue == sender.storedPreferences.defaultTarget)
  }

  @Test("iTRN-14: 今出している件を消したら、その後の言い直しでも書き戻さない")
  func removedEntryIsNotRecordedAgain() async {
    let model = model()
    await translated(model)
    guard let id = history.recorded.last?.id else {
      Issue.record("保存されていない")
      return
    }
    await model.removeHistory(id)
    let count = history.recorded.count
    model.adjust(.shorter)
    await model.waitForSending()
    #expect(history.recorded.count == count)
  }

  @Test("iTRN-16: 設定で選んだ値を保存する。訳す先の既定は入力画面で選び直した言語と同じ値")
  func savesSettings() {
    let model = model()

    model.setDefaultTarget(.korean)
    model.setShowsKeyPhrases(false)
    model.setHistoryEnabled(false)
    model.setHistoryRetention(.thirtyDays)

    let stored = sender.storedPreferences
    #expect(stored.lastTarget == TextLanguage.korean.rawValue)
    #expect(model.target == .korean)
    #expect(model.defaultTarget == .korean)
    #expect(!stored.showsKeyPhrases)
    #expect(!stored.historyEnabled)
    #expect(stored.historyRetention == .thirtyDays)
    #expect(!model.showsKeyPhrases)
    #expect(!model.historyEnabled)
  }
}

/// 本番の履歴の読み書き（メモリの中のデータベースを使う）
@MainActor
struct MainAppTranslationHistoryTests {
  @Test("iTRN-14: 本番の読み書きで、有効なら保存して読め、無効なら保存しない", arguments: [true, false])
  func recordsToDatabase(enabled: Bool) async throws {
    let database = try UtterDatabase.inMemory()
    var settings = AppSettings()
    settings.translationPreferences.historyEnabled = enabled
    let history = MainAppTranslationHistory(
      settings: { [settings] in settings }, database: { database })
    let sender = StubTranslationScreenSender()
    let model = TranslationScreenModel(
      sender: sender, detector: StubLanguageDetector(.language(.english)),
      dictionaryTerms: { [] }, copy: { _ in }, history: history)
    model.input = "Thanks."
    model.translate()
    await model.waitForSending()

    let stored = try TranslationHistoryStore(
      database: database, removalGate: InputHistoryRemovalGate()
    ).entries(limit: 10)
    #expect(stored.map(\.source) == (enabled ? ["Thanks."] : []))
    await model.loadHistory()
    #expect(model.historyEntries.count == stored.count)
  }
}

/// 翻訳の履歴の Stub（ディスクに出ない）
@MainActor
final class StubTranslationHistory: TranslationHistoryAccess {
  var isEnabled = true
  var stored: [TranslationHistoryEntry] = []
  private(set) var recorded: [TranslationHistoryEntry] = []
  private(set) var removed: [UUID] = []
  private(set) var removedAll = false
  /// すべて消す操作を失敗させる
  var failsRemoveAll = false
  private(set) var removedExpired = false

  func currentGeneration() -> InputHistoryRemovalGate.Generation {
    InputHistoryRemovalGate().current
  }

  func record(_ entry: TranslationHistoryEntry, generation: InputHistoryRemovalGate.Generation)
    async
  {
    recorded.append(entry)
  }

  func entries() async -> [TranslationHistoryEntry] { stored }

  func remove(_ id: UUID) async { removed.append(id) }

  func removeAll() async -> Bool {
    removedAll = !failsRemoveAll
    return removedAll
  }

  func removeExpired() async { removedExpired = true }
}
