import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

@testable import UtteriOSKit

/// 録音中の途中の文字を Claude で整形して表示に使う（iOS-04）。保存する結果は止めた後の整形で作る。
@MainActor
struct RecordingSessionLiveTranscriptTests {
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
    try ConsentSettingsController(store: settingsStore).setGranted(
      true, for: CloudFixtures.claudeConsent)
    try keyStore.save(APIKey("sk-ant-test"))
  }

  private func model(provider: StubAIProvider) throws -> RecordingSessionModel {
    let createdAt = createdAt
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)))
    return RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: [.partial("クロードコードで書いた")]),
      cloudRefinement: CloudRefinement(
        settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budget,
        makeProvider: { _, _ in provider }, date: { createdAt },
        sensitivity: { .allowedInput }),
      storage: SharedResultStorage(
        store: SharedResultStore(directory: directory.url), sharing: .appGroup),
      copier: RecordingCopier(),
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
      date: { createdAt })
  }

  @Test("iOS-04: 録音中の途中の文字を Claude で整形して表示に使う")
  func refinesLiveTranscript() async throws {
    let provider = StubAIProvider(behavior: .respond("Claude Codeで書いた。"))
    let model = try model(provider: provider)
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
    let provider = StubAIProvider(behavior: .respond("Claude Codeで書いた。"))
    let model = try model(provider: provider)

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
