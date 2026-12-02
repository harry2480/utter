import Foundation
import Synchronization
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// Compose の送信部（iOS-11, AC-06, AC-12, AI-04, #276）
@MainActor
struct CloudComposeTests {
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let keyStore = StubAPIKeyStore()
  private let instruction = "明日の会議に10分遅れると伝える丁寧なメール"
  private let draft = "明日の会議ですが、10分ほど遅れます。申し訳ありません。"
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    // 整形の処理系が Local Basic でも Compose は使える
    try settingsStore.save(AppSettings(refinementEngine: .localBasic))
  }

  private func compose(provider: StubAIProvider, budget: StubBudgetSource) -> CloudCompose {
    let date = date
    return CloudCompose(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
      makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .allowedInput })
  }

  private func budget() throws -> StubBudgetSource {
    StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
  }

  private func grant(_ scope: ConsentScope) throws {
    try ConsentSettingsController(store: settingsStore).setGranted(true, for: scope)
  }

  @Test("iOS-11: Compose の同意・API キーがそろえば、指示だけを Claude へ1回送り、下書きを返す")
  func allPresentComposes() async throws {
    try grant(.transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let budget = try budget()
    let outcome = try await compose(provider: provider, budget: budget).compose(instruction)
    #expect(outcome == .drafted(draft))
    #expect(await provider.receivedComposeRequests.map(\.instruction) == [instruction])
    #expect(await provider.callCount == 0)
    #expect(await budget.finishCount == 1)
  }

  @Test("AC-06: 整形の同意だけでは送らない（外部送信0件）")
  func refinementConsentDoesNotSend() async throws {
    try grant(CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let budget = try budget()
    let outcome = try await compose(provider: provider, budget: budget).compose(instruction)
    #expect(outcome == .failed(.consentNotGranted))
    #expect(await provider.composeCallCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("AC-12: API キーがなければ、予算を予約せず送らない")
  func missingKeyDoesNotSend() async throws {
    try grant(.transmission(.compose(.claude)))
    let provider = StubAIProvider(behavior: .respond(draft))
    let budget = try budget()
    let outcome = try await compose(provider: provider, budget: budget).compose(instruction)
    #expect(outcome == .failed(.apiKeyNotSet))
    #expect(await provider.composeCallCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("出力の上限を Compose 用に絞って送り、統計に用途 compose で記録する")
  func usesComposeMaxTokensAndRecordsUsage() async throws {
    try grant(.transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let usage = StubUsageEventRecorder()
    let configurations = ConfigurationLog()
    let date = date
    let compose = CloudCompose(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: try budget(),
      makeProvider: { configuration, _ in
        configurations.append(configuration.maxTokens)
        return provider
      }, date: { date }, sensitivity: { .allowedInput }, usage: usage)
    #expect(try await compose.compose(instruction) == .drafted(draft))
    #expect(configurations.values == [CloudCompose.maxOutputTokens])
    #expect(usage.events.map(\.purpose) == [.compose])
    #expect(usage.events.first?.outcome == .succeeded)
  }

  @Test("7章: 機密入力の判定なら送らない")
  func sensitiveInputDoesNotSend() async throws {
    try grant(.transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let date = date
    let compose = CloudCompose(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: try budget(),
      makeProvider: { _, _ in provider }, date: { date }, sensitivity: { .secureFieldInput })
    #expect(try await compose.compose(instruction) == .failed(.sensitiveInput))
    #expect(await provider.composeCallCount == 0)
  }

  @Test("使えるかの区分は同意とキーから決める（キーの値は持たない）")
  func availability() throws {
    #expect(
      CloudCompose.availability(settings: settingsStore.load(), apiKeyStore: keyStore)
        == .consentNotGranted)
    try grant(.transmission(.compose(.claude)))
    #expect(
      CloudCompose.availability(settings: settingsStore.load(), apiKeyStore: keyStore)
        == .apiKeyNotSet)
    try keyStore.save(APIKey("sk-ant-test"))
    #expect(
      CloudCompose.availability(settings: settingsStore.load(), apiKeyStore: keyStore)
        == .available)
  }
}

/// 送信部を作るときに渡した出力の上限を控える
private final class ConfigurationLog: Sendable {
  private let storage = Mutex<[Int]>([])
  var values: [Int] { storage.withLock { $0 } }
  func append(_ value: Int) { storage.withLock { $0.append(value) } }
}

/// Compose の録音（iOS-11, #276）。目的が Compose のときは整形ではなく文章を作り、下書きとして共有結果に書く
@MainActor
struct RecordingSessionComposeTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let recorder = FakeRecorder()
  private let keyStore = StubAPIKeyStore()
  private let instruction = "えーと明日の会議に遅れると伝えて"
  private let draft = "明日の会議に遅れます。申し訳ありません。"
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
  }

  private var store: SharedResultStore { SharedResultStore(directory: directory.url) }

  private func model(provider: StubAIProvider) throws -> RecordingSessionModel {
    let createdAt = createdAt
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    return RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: [.confirmed(instruction)]),
      cloudRefinement: CloudRefinement(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt },
        sensitivity: { .allowedInput }, requiresCloud: true),
      cloudCompose: CloudCompose(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt }, sensitivity: { .allowedInput }),
      storage: SharedResultStorage(store: store, sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { createdAt })
  }

  private func record(_ model: RecordingSessionModel, composing: Bool) async -> SessionID {
    let id = SessionID()
    await model.startRecording(sessionID: id, composing: composing)
    recorder.emit(seconds: 1)
    model.stopRecording()
    return id
  }

  @Test("iOS-11: 作った文章を下書きの種類で保存し、整形としては送らない")
  func savesDraft() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: .transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let model = try model(provider: provider)

    let id = await record(model, composing: true)

    #expect(await waitUntil { model.phase == .idle })
    let saved = try await store.load(sessionID: id)
    #expect(saved?.text == draft)
    #expect(saved?.kind == .draft)
    #expect(await provider.composeCallCount == 1)
    #expect(await provider.callCount == 0)
  }

  @Test("iOS-11, AC-06: 同意がなければ送らず、Local Basic で整えた指示だけを「指示だけ」の種類で保存する")
  func failureSavesInstructionOnly() async throws {
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let model = try model(provider: provider)

    let id = await record(model, composing: true)

    #expect(await waitUntil { model.phase == .idle })
    let saved = try await store.load(sessionID: id)
    #expect(saved?.kind == .instructionOnly)
    #expect(saved?.text.contains("えーと") == false)
    #expect(saved?.text.contains("明日の会議") == true)
    #expect(model.refinementNotice == .consentNotGranted)
    #expect(await provider.composeCallCount == 0)
    #expect(await provider.callCount == 0)
  }

  @Test("下書きを手で直しても、種類（下書き）を引き継ぐ")
  func replacingDraftKeepsKind() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: .transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let model = try model(provider: StubAIProvider(behavior: .respond(draft)))
    let id = await record(model, composing: true)
    #expect(await waitUntil { model.phase == .idle })
    #expect(await model.editableText(of: id) == draft)
    let replaced = try #require(await model.replaceResult(id, with: "直した下書き"))
    #expect(try await store.load(sessionID: replaced.sessionID)?.kind == .draft)
    // 下書きは直しても、元のアプリに戻ったときに自動では入れない
    #expect(replaced.kind == .draft)
    #expect(!replaced.allowsAutomaticInsertion)
  }

  @Test("直している間に下書きが消えても、直す画面で読んだ種類を引き継ぎ、自動では入れない")
  func replacingDiscardedDraftKeepsKind() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: .transmission(.compose(.claude)))
    try keyStore.save(APIKey("sk-ant-test"))
    let model = try model(provider: StubAIProvider(behavior: .respond(draft)))
    let id = await record(model, composing: true)
    #expect(await waitUntil { model.phase == .idle })
    #expect(await model.editableText(of: id) == draft)
    #expect(await model.discardResult(id))
    let replaced = try #require(await model.replaceResult(id, with: "直した下書き"))
    #expect(replaced.original == .notFound)
    #expect(try await store.load(sessionID: replaced.sessionID)?.kind == .draft)
    #expect(!replaced.allowsAutomaticInsertion)
  }

  @Test("Compose の後に同じモデルで音声入力すると、整形結果に戻る")
  func composeFlagResets() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: .transmission(.compose(.claude)))
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(draft))
    let model = try model(provider: provider)
    _ = await record(model, composing: true)
    #expect(await waitUntil { model.phase == .idle })
    let second = await record(model, composing: false)
    #expect(await waitUntil { model.phase == .idle })
    #expect(try await store.load(sessionID: second)?.kind == .refined)
    #expect(await provider.composeCallCount == 1)
    #expect(await provider.callCount == 1)
  }

  @Test("目的が音声入力なら今までどおり整形結果の種類で保存する")
  func dictationUnchanged() async throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond("明日の会議に遅れると伝えて。"))
    let model = try model(provider: provider)

    let id = await record(model, composing: false)

    #expect(await waitUntil { model.phase == .idle })
    #expect(try await store.load(sessionID: id)?.kind == .refined)
    #expect(await provider.composeCallCount == 0)
  }
}
