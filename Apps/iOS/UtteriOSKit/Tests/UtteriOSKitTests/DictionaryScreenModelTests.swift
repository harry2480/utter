import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

@testable import UtteriOSKit

/// iOS の「辞書」タブ（TXT-03, #298）
@MainActor
struct DictionaryScreenModelTests {
  private let database: UtterDatabase

  init() throws {
    database = try UtterDatabase.inMemory()
  }

  private func model() -> DictionaryScreenModel {
    let database = database
    return DictionaryScreenModel(database: { database })
  }

  @Test("辞書語を足し・消しでき、空・重複は足さない")
  func terms() async {
    let model = model()
    await model.load()
    #expect(await model.addTerm(" Claude Code "))
    #expect(model.terms == ["Claude Code"])
    #expect(!(await model.addTerm("Claude Code")))
    #expect(model.errorMessage != nil)
    #expect(!(await model.addTerm("  ")))
    await model.removeTerm("Claude Code")
    #expect(model.terms.isEmpty)
  }

  @Test("置換を足し・消しでき、読みが空・同じ読みの置換は足さない")
  func rules() async {
    let model = model()
    await model.load()
    #expect(await model.addRule(pattern: "あーるえぬ", replacement: "RN"))
    #expect(model.rules.map(\.pattern) == ["あーるえぬ"])
    #expect(!(await model.addRule(pattern: "", replacement: "X")))
    #expect(!(await model.addRule(pattern: "あーるえぬ", replacement: "React Native")))
    await model.removeRule(pattern: "あーるえぬ")
    #expect(model.rules.isEmpty)
  }

  /// 最初の1回だけ開けないデータベース
  private final class FailingOnce: Sendable {
    struct OpenFailure: Error {}
    private let failed = Mutex(false)
    private let database: UtterDatabase

    init(_ database: UtterDatabase) {
      self.database = database
    }

    func open() throws -> UtterDatabase {
      let shouldFail = failed.withLock { failed in
        defer { failed = true }
        return !failed
      }
      if shouldFail { throw OpenFailure() }
      return database
    }
  }

  @Test("読み込みに失敗した後、読み込めたら読み込みの失敗の表示を消す")
  func clearsLoadErrorAfterSuccessfulLoad() async {
    let opener = FailingOnce(database)
    let model = DictionaryScreenModel(database: { try opener.open() })
    await model.load()
    #expect(model.errorMessage == DictionaryScreenModel.loadFailureMessage)
    #expect(!model.isLoaded)
    await model.load()
    #expect(model.errorMessage == nil)
    #expect(model.isLoaded)
  }

  @Test("読み込めても、ほかの操作の失敗の表示は消さない")
  func keepsOperationErrorOnLoad() async {
    let model = model()
    await model.load()
    #expect(!(await model.addTerm("  ")))
    let message = model.errorMessage
    #expect(message != nil)
    await model.load()
    #expect(model.errorMessage == message)
  }

  @Test("読み込みに失敗していても、保存済みと同じ読みの置換は上書きせずに断る")
  func rejectsRuleConflictingWithStoredRule() async throws {
    try DictionaryStore(database: database).saveRule(
      StoredReplacementRule(pattern: "あーるえぬ", replacement: "RN"))
    let opener = FailingOnce(database)
    let model = DictionaryScreenModel(database: { try opener.open() })
    await model.load()
    #expect(model.rules.isEmpty)

    #expect(!(await model.addRule(pattern: "あーるえぬ", replacement: "React Native")))
    #expect(model.errorMessage == DictionaryScreenModel.conflictingRuleMessage)
    #expect(
      try DictionaryStore(database: database).contents().rules == [
        StoredReplacementRule(pattern: "あーるえぬ", replacement: "RN")
      ])
    // 断った後に読み直し、ぶつかった保存済みの置換を出す
    #expect(model.rules.map(\.replacement) == ["RN"])
  }

  @Test("画面を読み込んだ後にほかで保存された同じ読みの置換も、上書きせずに断る")
  func rejectsRuleSavedAfterLoad() async throws {
    let model = model()
    await model.load()
    try DictionaryStore(database: database).saveRule(
      StoredReplacementRule(pattern: "あーるえぬ", replacement: "RN"))
    #expect(!(await model.addRule(pattern: "あーるえぬ", replacement: "React Native")))
    #expect(
      try DictionaryStore(database: database).contents().rules.map(\.replacement) == ["RN"])
  }

  @Test("辞書語に読みを付けて足し・直せる。ひらがなでない読み・ほかの語と同じ表記は保存しない")
  func termsWithReadings() async throws {
    let model = model()
    await model.load()
    #expect(await model.addTerm("Claude Code", reading: " くろーどこーど "))
    #expect(await model.addTerm("utter"))
    #expect(!(await model.addTerm("GRDB", reading: "ジーアールディービー")))
    #expect(model.errorMessage == DictionaryScreenModel.invalidReadingMessage)
    #expect(
      model.termEntries == [
        StoredDictionaryTerm(spelling: "Claude Code", reading: "くろーどこーど"),
        StoredDictionaryTerm(spelling: "utter"),
      ])
    #expect(await model.updateTerm("utter", spelling: " utter ", reading: "あったー"))
    #expect(!(await model.updateTerm("utter", spelling: "Claude Code", reading: "")))
    #expect(!(await model.updateTerm("utter", spelling: "utter", reading: "ab")))
    #expect(await model.updateTerm("Claude Code", spelling: "Claude", reading: ""))
    #expect(
      model.termEntries == [
        StoredDictionaryTerm(spelling: "Claude"),
        StoredDictionaryTerm(spelling: "utter", reading: "あったー"),
      ])
  }

  @Test("読み込むたびに、読みのある語の読みと表記だけをキーボードに書き出す")
  func exportsTermsWithReadingsToKeyboard() async throws {
    let directory = TemporaryDirectory()
    let keyboard = KeyboardUserDictionaryStore(directory: directory.url, fileProtection: .none)
    let database = database
    let model = DictionaryScreenModel(database: { database }, keyboardDictionary: keyboard)
    await model.load()
    #expect(try keyboard.load().isEmpty)
    await model.addTerm("Claude Code", reading: "くろーどこーど")
    await model.addTerm("utter")
    await model.addRule(pattern: "あーるえぬ", replacement: "RN")
    await model.waitForKeyboardExport()
    #expect(
      try keyboard.load() == [
        KeyboardUserDictionaryEntry(reading: "くろーどこーど", spelling: "Claude Code")
      ])
    await model.removeTerm("Claude Code")
    await model.waitForKeyboardExport()
    #expect(try keyboard.load().isEmpty)
  }

  @Test("読み込みを重ねても、後から始めた読み込みより遅く終わった古い読み込みはキーボードに書かない")
  func exportsLatestContentsWhenLoadsOverlap() async throws {
    let directory = TemporaryDirectory()
    let keyboard = KeyboardUserDictionaryStore(directory: directory.url, fileProtection: .none)
    let database = database
    try DictionaryStore(database: database).addTerm("Claude Code", reading: "くろーどこーど")
    // 最初の読み込みだけ、辞書を読む直前で止める
    let entered = DispatchSemaphore(value: 0)
    let gate = DispatchSemaphore(value: 0)
    let calls = Mutex(0)
    let model = DictionaryScreenModel(
      database: {
        let call = calls.withLock { count in
          count += 1
          return count
        }
        if call == 1 {
          entered.signal()
          gate.wait()
        }
        return database
      }, keyboardDictionary: keyboard)
    async let first: Void = model.load()
    await Task.detached { waitBlocking(entered) }.value
    // 後から始めた読み込みが先に終わり、その内容を書く
    await model.load()
    await model.waitForKeyboardExport()
    let expected = [KeyboardUserDictionaryEntry(reading: "くろーどこーど", spelling: "Claude Code")]
    #expect(try keyboard.load() == expected)
    // 内容を変えてから古い読み込みを終わらせても、その内容では上書きしない
    try DictionaryStore(database: database).removeTerm("Claude Code")
    gate.signal()
    await first
    await model.waitForKeyboardExport()
    #expect(try keyboard.load() == expected)
  }

  @Test("画面の一覧が古くても、保存済みの語に読みを付けて足したことにしない。NFD の読みは NFC にそろえ、空の読みは消す")
  func rejectsReadingForExistingTermAndNormalizes() async throws {
    let database = database
    try DictionaryStore(database: database).addTerm("Claude")
    let model = model()
    // 読み込む前（一覧が空）に足す
    #expect(!(await model.addTerm("Claude", reading: "くろーど")))
    #expect(model.errorMessage == "同じ語がすでにあります。")
    // 「か」＋結合用濁点（NFD）
    #expect(await model.addTerm("画", reading: "\u{304B}\u{3099}"))
    #expect(model.termEntries.last == StoredDictionaryTerm(spelling: "画", reading: "が"))
    #expect(await model.updateTerm("画", spelling: "画", reading: " "))
    #expect(
      try DictionaryStore(database: database).termEntries().last
        == StoredDictionaryTerm(spelling: "画"))
  }

  @Test("保存した辞書を録音の整形に使う形で読める")
  func loadsForRefinement() async throws {
    let model = model()
    await model.load()
    await model.addTerm("Claude Code")
    await model.addRule(pattern: "あーるえぬ", replacement: "RN")
    let database = database
    let loaded = DictionaryScreenModel.load(database: { database })
    let dictionary = try #require(loaded)
    #expect(dictionary.terms.map(\.spelling) == ["Claude Code"])
    let request = RefinementRequestPreparer(dictionary: dictionary).prepare(
      transcript: "あーるえぬで作る", mode: .natural)
    #expect(request.text.contains("RN"))
    #expect(request.dictionaryTerms == ["Claude Code"])
  }
}

/// 録音の整形が辞書とカスタム指示を Claude に添える（#298）
@MainActor
struct RecordingSessionDictionaryTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let recorder = FakeRecorder()
  private let keyStore = StubAPIKeyStore()
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
  }

  @Test("置換を適用した本文に、辞書語とカスタム指示を添えて送る")
  func sendsDictionaryAndCustomInstruction() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond("RN で作ります。"))
    let createdAt = createdAt
    let dictionary = try UserDictionary(
      terms: [DictionaryTerm("Claude Code")],
      rules: [ReplacementRule(pattern: "あーるえぬ", replacement: "RN")])
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    let model = RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: [.confirmed("あーるえぬで作ります")]),
      dictionary: { dictionary }, customInstruction: { "句点を付ける" },
      cloudRefinement: CloudRefinement(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt },
        sensitivity: { .allowedInput }, requiresCloud: true),
      storage: SharedResultStorage(
        store: SharedResultStore(directory: directory.url), sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { createdAt })

    await model.startRecording()
    recorder.emit(seconds: 1)
    model.stopRecording()
    #expect(await waitUntil { model.phase == .idle })
    let requests = await provider.receivedRequests
    #expect(requests.first?.text.contains("RN") == true)
    #expect(requests.first?.dictionaryTerms == ["Claude Code"])
    #expect(requests.first?.customInstruction == "句点を付ける")
  }
}

/// 非同期の文脈からセマフォを待つ（`Task.detached` の中で呼ぶ）
private func waitBlocking(_ semaphore: DispatchSemaphore) {
  semaphore.wait()
}
