import Foundation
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
