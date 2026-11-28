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

  private func model(
    provider: StubAIProvider, steps: [StubSpeechRecognizer.Step] = [.partial("クロードコードで書いた")],
    onBudgetBegin: @escaping @Sendable () async -> Void = {}
  ) throws -> RecordingSessionModel {
    let createdAt = createdAt
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: YearMonth(year: 2027, month: 1)),
      onBegin: onBudgetBegin)
    return RecordingSessionModel(
      recorder: recorder,
      recognizer: StubSpeechRecognizer(steps: steps),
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

  @Test("iOS-04: 途中の文字の整形を待つ間に取り消して次の録音を始めても、次の録音の途中の整形を待ってから整形する")
  func cancelledRecordingDoesNotDropNextLiveRefinement() async throws {
    let gate = BudgetBeginGate()
    let provider = StubAIProvider(behavior: .echo)
    let model = try model(
      provider: provider, steps: [.confirmed("クロードコードで書いた")],
      onBudgetBegin: { await gate.wait() })
    model.refinesLiveTranscript = true
    let waits = LiveRefinementWaitLog()
    model.onLiveRefinementWait = { waits.events.append($0) }

    // 録音A：途中の文字の整形が予算の確認で止まっている間に止め、止めた後の整形をその完了待ちにする
    await model.startRecording()
    #expect(await waitUntilAsync { await gate.waitingCount == 1 })
    model.stopRecording()
    #expect(await waitUntil { waits.events == [.began] })
    // 待つ間にAを取り消し、録音Bを始める。Bの途中の文字の整形も予算の確認で止まる
    model.cancel()
    await model.startRecording()
    #expect(await waitUntilAsync { await gate.waitingCount == 2 })

    // Aの途中の整形を終わらせ、Aの止めた後の整形が待ち終える（Bの途中の整形を外さずに抜ける）まで待つ
    await gate.releaseFirst()
    #expect(await waitUntil { waits.events == [.began, .ended] })

    // Bを止めると、止めた後の整形はBの途中の整形の完了を待ち始め、予算の確認には進まない
    model.stopRecording()
    #expect(await waitUntil { waits.events == [.began, .ended, .began] })
    #expect(await gate.waitingCount == 1)

    await gate.open()
    #expect(await waitUntil { model.phase != .refining })
  }
}

/// 止めた後の整形が途中の文字の整形を待ち始めた・待ち終えた順
@MainActor
private final class LiveRefinementWaitLog {
  var events: [RecordingSessionModel.LiveRefinementWait] = []
}

/// 予算の確認（`begin`）を、開けるまで止めておく
private actor BudgetBeginGate {
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var isOpen = false

  var waitingCount: Int { waiters.count }

  func wait() async {
    guard !isOpen else { return }
    await withCheckedContinuation { waiters.append($0) }
  }

  func releaseFirst() {
    guard !waiters.isEmpty else { return }
    waiters.removeFirst().resume()
  }

  func open() {
    isOpen = true
    let waiters = waiters
    self.waiters = []
    for waiter in waiters { waiter.resume() }
  }
}

/// 録音中の様子が変わった回数
@MainActor
private final class LiveCaptureCounter {
  var count = 0
}
