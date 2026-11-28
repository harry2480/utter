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

    #expect(try await store.load(sessionID: replacement)?.text == "手で直した文。")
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
    #expect(await model.discardResult(original))

    let replacement = try #require(await model.replaceResult(original, with: "手で直した文。"))

    let saved = try await store.load(sessionID: replacement)
    #expect(saved?.text == "手で直した文。")
    #expect(saved?.status == .ready)
  }

  @Test("iOS-04: 録音中の途中の文字を Claude で整形して表示に使い、保存する結果は止めた後の整形で作る")
  func refinesLiveTranscript() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond("Claude Codeで書いた。"))
    let model = try model(
      provider: provider,
      recognizer: StubSpeechRecognizer(steps: [.partial("クロードコードで書いた")]))
    model.refinesLiveTranscript = true
    let live = LiveCaptureCounter()
    model.onLiveCaptureChanged = { _ in live.count += 1 }

    await model.startRecording()
    #expect(await waitUntil { model.liveTranscript == "Claude Codeで書いた。" })
    #expect(live.count >= 2)
    // 表示のための整形は録音を始めてから1回だけ（文字が増えていなければ送らない）
    #expect(await provider.callCount == 1)
    model.cancel()
  }

  @Test("iOS-04: 途中の文字の整形を使わない設定では、整形前の途中の文字をそのまま出す")
  func liveTranscriptWithoutRefinement() async throws {
    try grantConsentAndKey()
    let provider = StubAIProvider(behavior: .respond("Claude Codeで書いた。"))
    let model = try model(
      provider: provider,
      recognizer: StubSpeechRecognizer(steps: [.partial("クロードコードで書いた")]))

    await model.startRecording()
    #expect(await waitUntil { model.liveTranscript == "クロードコードで書いた" })
    try? await Task.sleep(for: .milliseconds(50))
    #expect(await provider.callCount == 0)
    model.cancel()
  }
}

/// 録音中の様子が変わった回数
@MainActor
private final class LiveCaptureCounter {
  var count = 0
}
