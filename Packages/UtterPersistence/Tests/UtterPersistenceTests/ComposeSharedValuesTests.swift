import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// Compose（iOS-11, #276）で共有する値の互換性
struct ComposeSharedValuesTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test("共有結果の種類は保存して読み直しても同じ。種類のない古い保存値は整形結果として読む")
  func sharedResultKind() throws {
    for kind in [SharedResultKind.refined, .draft, .instructionOnly] {
      let result = SharedResult(sessionID: SessionID(), text: "本文", createdAt: now, kind: kind)
      let decoded = try JSONDecoder().decode(
        SharedResult.self, from: JSONEncoder().encode(result))
      #expect(decoded == result)
      #expect(decoded.kind == kind)
    }
    let legacy = SharedResult(sessionID: SessionID(), text: "本文", createdAt: now)
    var object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
    object.removeValue(forKey: "kind")
    let decoded = try JSONDecoder().decode(
      SharedResult.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.kind == .refined)
    #expect(decoded.text == "本文")
  }

  @Test("文字列表現に本文を出さない（種類は出す）")
  func description() {
    let result = SharedResult(
      sessionID: SessionID(), text: "秘密の下書き", createdAt: now, kind: .draft)
    #expect(!String(describing: result).contains("秘密"))
    #expect(String(describing: result).contains("draft"))
  }

  @Test("待機の合図の目的は Compose を保存して読み直せる。目的のない古い保存値は音声入力として読む")
  func standbyPurpose() throws {
    let command = StandbyCommand(
      sequence: 1, action: .start, sessionID: SessionID(), issuedAt: now, purpose: .compose)
    let decoded = try JSONDecoder().decode(
      StandbyCommand.self, from: JSONEncoder().encode(command))
    #expect(decoded.purpose == .compose)
    var object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
    object.removeValue(forKey: "purpose")
    let legacy = try JSONDecoder().decode(
      StandbyCommand.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(legacy.purpose == .dictation)
  }

  @Test("本体アプリの状態は Compose の可否を保存でき、古い保存値では持たない")
  func hostAppStatus() throws {
    let status = HostAppStatus(
      observedAt: now, deniedPermissions: [], speechModel: .ready, usesCloudRefinement: true,
      compose: .apiKeyNotSet)
    let decoded = try JSONDecoder().decode(
      HostAppStatus.self, from: JSONEncoder().encode(status))
    #expect(decoded.compose == .apiKeyNotSet)
    var object = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(status)) as? [String: Any])
    object.removeValue(forKey: "compose")
    let legacy = try JSONDecoder().decode(
      HostAppStatus.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(legacy.compose == nil)
  }
}

/// キーボードが読むプレビューと種類（iOS-11, #277）
struct SharedResultPreviewWithKindTests {
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    "SharedResultPreviewWithKindTests-\(UUID().uuidString)")
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private struct NoInserter: SharedResultTextInserter {
    func insert(
      _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
    ) async -> SharedResultInsertionConfirmation { .unknown }
  }

  @Test("プレビューと種類を同じ読み込みから返し、結果がなければ種類は nil")
  func previewWithKind() async throws {
    let store = SharedResultStore(directory: directory)
    let now = now
    let coordinator = SharedResultInsertionCoordinator(
      store: store, inserter: NoInserter(), now: { now })
    let missing = try await coordinator.previewWithKind(sessionID: SessionID())
    #expect(missing.preview == .notFound)
    #expect(missing.kind == nil)
    for kind in [SharedResultKind.refined, .draft, .instructionOnly] {
      let id = SessionID()
      try await store.save(
        SharedResult(sessionID: id, text: "本文", createdAt: now, kind: kind),
        expectedRevision: nil)
      let loaded = try await coordinator.previewWithKind(sessionID: id)
      #expect(loaded.kind == kind)
      guard case .insertable(let text, _) = loaded.preview else {
        Issue.record("挿入できるプレビューにならない: \(loaded.preview)")
        continue
      }
      #expect(text == "本文")
    }
  }
}
