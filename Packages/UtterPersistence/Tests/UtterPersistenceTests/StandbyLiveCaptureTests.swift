import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 待機セッションの録音中の様子（iOS-04）。音量と途中の文字だけを持ち、音声は持たない。
struct StandbyLiveCaptureTests {
  private let directory = TemporaryDirectory()
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test("iOS-04: 音量は 0〜1 に収め、非有限の値は 0 にし、上限を超えた音量・文字は古いものから捨てる")
  func sanitizes() {
    let live = StandbyLiveCapture(
      sessionID: SessionID(), levels: [-1, 2, .nan, .infinity, 0.5], updatedAt: now)
    #expect(live.levels == [0, 1, 0, 0, 0.5])

    let many = (0..<100).map { Float($0) / 100 }
    let long = String(repeating: "あ", count: 300) + "最後"
    let trimmed = StandbyLiveCapture(
      sessionID: SessionID(), levels: many, transcript: long, updatedAt: now)
    #expect(trimmed.levels.count == StandbyLiveCapture.levelCapacity)
    #expect(trimmed.levels.last == 0.99)
    #expect(trimmed.transcript.count == StandbyLiveCapture.transcriptCapacity)
    #expect(trimmed.transcript.hasSuffix("最後"))
  }

  @Test("iOS-04: 同じセッションの新しいものだけを出す。別のセッション・古いものは出さない")
  func currentForSession() {
    let session = SessionID()
    let live = StandbyLiveCapture(sessionID: session, levels: [0.5], updatedAt: now)

    #expect(live.isCurrent(for: session, at: now.addingTimeInterval(0.5)))
    #expect(!live.isCurrent(for: SessionID(), at: now))
    #expect(!live.isCurrent(for: session, at: now.addingTimeInterval(2)))
  }

  @Test("iOS-04: 本体アプリが書いた様子をキーボードが読め、消すと読めない。書いていなければ nil")
  func saveLoadAndClear() async throws {
    let store = StandbySessionStore(directory: directory.url)
    #expect(try await store.loadLiveCapture() == nil)
    let live = StandbyLiveCapture(
      sessionID: SessionID(), levels: [0.1, 0.9], transcript: "明日の会議", updatedAt: now)

    try await store.saveLiveCapture(live)
    #expect(try await StandbySessionStore(directory: directory.url).loadLiveCapture() == live)

    try await store.clearLiveCapture()
    #expect(try await store.loadLiveCapture() == nil)
    // 書いていなくても消せる
    try await store.clearLiveCapture()
  }

  @Test("iOS-04: 文字列表現に途中の文字を出さない")
  func descriptionHidesTranscript() {
    let live = StandbyLiveCapture(
      sessionID: SessionID(), levels: [], transcript: "秘密の話", updatedAt: now)
    #expect(!String(describing: live).contains("秘密"))
    #expect(!String(reflecting: live).contains("秘密"))
    #expect(!String(describing: Mirror(reflecting: live).children.map(\.value)).contains("秘密"))
    #expect(Mirror(reflecting: live).children.compactMap(\.label) == ["description"])
  }
}
