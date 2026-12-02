import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// 挿入前の結果を声で直す（iOS-04）。話した内容を直し方の指示として、整形の同意で Claude に書き換えてもらう。
@MainActor
struct RecordingSessionRevisionTests {
  private let directory = TemporaryDirectory()
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let recorder = FakeRecorder()
  private let keyStore = StubAPIKeyStore()
  private let originalText = "明日の会議は10時からです。"
  private let instruction = "会議を打ち合わせに変えて"
  private let revisedText = "明日の打ち合わせは10時からです。"
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
  }

  private var store: SharedResultStore { SharedResultStore(directory: directory.url) }

  private func model(
    provider: StubAIProvider, recognizer: (any SpeechRecognizer)? = nil
  ) throws -> RecordingSessionModel {
    let createdAt = createdAt
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    return RecordingSessionModel(
      recorder: recorder,
      recognizer: recognizer ?? StubSpeechRecognizer(steps: [.confirmed(instruction)]),
      cloudRefinement: CloudRefinement(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt },
        sensitivity: { .allowedInput }, requiresCloud: true),
      cloudRevision: CloudRevision(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt },
        sensitivity: { .allowedInput }),
      storage: SharedResultStorage(store: store, sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { createdAt })
  }

  private func grantConsentAndKey() throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
  }

  /// 挿入を待っている直す前の結果を保存する
  private func saveOriginal() async throws -> SessionID {
    let id = SessionID()
    try await store.save(
      SharedResult(
        sessionID: id, text: originalText, createdAt: createdAt,
        configuration: SharedResultConfiguration()),
      expectedRevision: nil)
    return id
  }

  private func revise(_ model: RecordingSessionModel, target: SessionID) async -> SessionID {
    let id = SessionID()
    await model.startRecording(sessionID: id, revising: target)
    recorder.emit(seconds: 1)
    model.stopRecording()
    return id
  }

  @Test("iOS-04: 声の指示で直した結果を新しいセッションで保存し、直す前の結果は挿入候補から外す")
  func savesRevisionAndDiscardsOriginal() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond(revisedText))
    let model = try model(provider: provider)
    let original = try await saveOriginal()

    let id = await revise(model, target: original)

    #expect(await waitUntil { model.phase == .idle })
    #expect(model.failure == nil)
    #expect(try await store.load(sessionID: id)?.text == revisedText)
    let remaining = try await store.load(sessionID: original)
    #expect(remaining == nil || remaining?.consumedAt != nil)
    // 送るのは直す前の自分の文章と声の指示だけで、整形（refine）としては送らない
    let requests = await provider.receivedEditRequests
    #expect(requests.map(\.selection) == [originalText])
    #expect(requests.map(\.instruction) == [instruction])
    #expect(requests.map(\.requiredConsent) == [.textRefinement(.claude)])
    #expect(await provider.callCount == 0)
  }

  @Test("iOS-04: Claude で直せなければ、直す前の結果を残して理由を知らせ、端末内で代わりに直さない")
  func failureKeepsOriginal() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .fail(.networkUnavailable))
    let model = try model(provider: provider)
    let original = try await saveOriginal()

    let id = await revise(model, target: original)

    #expect(await waitUntil { model.failure != nil })
    #expect(model.failure == .revisionFailed(.networkUnavailable))
    #expect(try await store.load(sessionID: id) == nil)
    #expect(try await store.load(sessionID: original)?.status == .ready)
  }

  @Test("iOS-04, AC-06: 整形に同意していなければ送らず、設定の不足として知らせる")
  func noConsentDoesNotSend() async throws {
    try keyStore.save(APIKey("sk-ant-test"))
    let provider = StubAIProvider(behavior: .respond(revisedText))
    let model = try model(provider: provider)
    let original = try await saveOriginal()

    _ = await revise(model, target: original)

    #expect(await waitUntil { model.failure != nil })
    #expect(model.failure == .revisionFailed(.consentNotGranted))
    #expect(await provider.editCallCount == 0)
    #expect(try await store.load(sessionID: original)?.status == .ready)
  }

  @Test("iOS-04: 直す結果が見つからなければ送らない")
  func missingTargetDoesNotSend() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond(revisedText))
    let model = try model(provider: provider)

    _ = await revise(model, target: SessionID())

    #expect(await waitUntil { model.failure != nil })
    #expect(model.failure == .revisionTargetMissing)
    #expect(await provider.editCallCount == 0)
  }

  @Test("iOS-05: 手で直した本文で挿入前の結果を置き換え、直す前の結果は挿入候補から外す")
  func replacesResultByHand() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()
    #expect(await model.editableText(of: original) == originalText)

    let replacement = try #require(await model.replaceResult(original, with: "  手で直した文。\n"))

    #expect(try await store.load(sessionID: replacement.sessionID)?.text == "手で直した文。")
    // 直す前の結果は挿入を待っていたため、元のアプリに戻ったときに自動で入れてよい
    #expect(replacement.original == .waiting)
    #expect(replacement.allowsAutomaticInsertion)
    let remaining = try await store.load(sessionID: original)
    #expect(remaining == nil || remaining?.consumedAt != nil)
    #expect(await model.editableText(of: original) == nil)
  }

  @Test("iOS-05: 空の本文では置き換えない")
  func doesNotReplaceWithEmpty() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()

    #expect(await model.replaceResult(original, with: " \n") == nil)
    #expect(try await store.load(sessionID: original)?.status == .ready)
  }

  @Test("iOS-05: 直している間にキーボードで消した結果でも、直した本文は保存して挿入できる")
  func savesEditEvenIfOriginalWasDiscarded() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()
    #expect(await model.editableText(of: original) == originalText)
    #expect(await model.discardResult(original))

    let replacement = try #require(await model.replaceResult(original, with: "手で直した文。"))

    let saved = try await store.load(sessionID: replacement.sessionID)
    #expect(saved?.text == "手で直した文。")
    #expect(saved?.status == .ready)
    // 直している間にキーボードで消していても、戻ったら直した文章を入れる（#299）
    #expect(replacement.original == .notFound)
    #expect(replacement.allowsAutomaticInsertion)
  }

  /// キーボードが直す前の結果の挿入を始めた状態にする。`completes` なら挿入済みまで記録し、削除はしない
  private func beginInsertingOriginal(_ id: SessionID, completes: Bool = false) async throws {
    var result = try #require(try await store.load(sessionID: id))
    let loaded = result.revision
    try result.beginInsertion(for: id, at: createdAt)
    if completes {
      try result.markConsumed(at: createdAt)
    }
    try await store.save(result, expectedRevision: loaded)
  }

  @Test("iOS-05: 直す前の結果がすでに入っていれば、直した本文は保存するが自動では入れない")
  func replaceAfterOriginalWasInsertedDoesNotInsertAutomatically() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()
    try await beginInsertingOriginal(original, completes: true)

    let replacement = try #require(await model.replaceResult(original, with: "手で直した文。"))

    #expect(replacement.original == .consumed)
    #expect(!replacement.allowsAutomaticInsertion)
    #expect(try await store.load(sessionID: replacement.sessionID)?.status == .ready)
  }

  @Test("iOS-05: 直す前の結果をキーボードが入れている間は、消さずに残し、自動では入れない")
  func replaceWhileOriginalIsInsertingDoesNotInsertAutomatically() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()
    try await beginInsertingOriginal(original)

    let replacement = try #require(await model.replaceResult(original, with: "手で直した文。"))

    #expect(replacement.original == .inserting)
    #expect(!replacement.allowsAutomaticInsertion)
    // 挿入と食い違わないよう、挿入中の結果は消さない
    let remaining = try await store.load(sessionID: original)
    #expect(remaining?.status == .inserting(startedAt: createdAt))
  }

  @Test("iOS-05: 直す前の結果が入ったか確かめる必要があれば、自動では入れない")
  func replaceWhenOriginalNeedsConfirmationDoesNotInsertAutomatically() async throws {
    let model = try model(provider: StubAIProvider(behavior: .respond(revisedText)))
    let original = try await saveOriginal()
    var result = try #require(try await store.load(sessionID: original))
    try result.beginInsertion(for: original, at: createdAt)
    try result.markInsertionUnknown()
    try await store.save(result, expectedRevision: 0)

    let replacement = try #require(await model.replaceResult(original, with: "手で直した文。"))

    #expect(replacement.original == .needsConfirmation)
    #expect(!replacement.allowsAutomaticInsertion)
    #expect(try await store.load(sessionID: original)?.status == .insertionUnknown)
  }

  @Test("iOS-04: 声で直している間に直す前の結果を消しても、直した結果は確かめてから入れられるよう保存する")
  func revisionSavedEvenIfOriginalDiscardedWhileRevising() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond(revisedText))
    // 直す前の結果を消すまで、書き換えの応答を止める
    await provider.holdResponses()
    let model = try model(provider: provider)
    let original = try await saveOriginal()

    let id = await revise(model, target: original)
    #expect(await waitUntilAsync { await provider.editCallCount == 1 })
    #expect(await model.discardResult(original))
    await provider.releaseResponses()

    #expect(await waitUntil { model.phase == .idle })
    #expect(model.failure == nil)
    #expect(try await store.load(sessionID: id)?.status == .ready)
    #expect(try await store.load(sessionID: original) == nil)
  }

  @Test("iOS-04: 声で直している間に直す前の結果が入っても、直した結果は保存し、直す前の結果には触れない")
  func revisionSavedEvenIfOriginalInsertedWhileRevising() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond(revisedText))
    // 直す前の結果が入るまで、書き換えの応答を止める
    await provider.holdResponses()
    let model = try model(provider: provider)
    let original = try await saveOriginal()

    let id = await revise(model, target: original)
    #expect(await waitUntilAsync { await provider.editCallCount == 1 })
    try await beginInsertingOriginal(original, completes: true)
    await provider.releaseResponses()

    #expect(await waitUntil { model.phase == .idle })
    #expect(model.failure == nil)
    // 直した結果は、キーボードが確かめる画面に出してから入れる（声で直した結果は自動では入れない）
    #expect(try await store.load(sessionID: id)?.text == revisedText)
    let remaining = try await store.load(sessionID: original)
    #expect(remaining == nil || remaining?.consumedAt != nil)
  }
}
