import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 入れた結果の控え（iOS-HIST-02, iAC-21）。キーボードは挿入を確かめたとき・「入っていた」を選んだときだけ控えを書き、
/// 「消す」・挿入を確かめられなかったときは書かない。控えはセッションIDだけを持つ
struct SharedResultInsertionReceiptTests {
  private let directory = TemporaryDirectory()
  private let receiptDirectory = TemporaryDirectory()
  private let sessionID = SessionID()
  private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

  private var receipts: SharedResultInsertionReceiptStore {
    SharedResultInsertionReceiptStore(directory: receiptDirectory.url)
  }

  private var store: SharedResultStore { SharedResultStore(directory: directory.url) }

  /// 決めた確認結果を返す挿入の口
  private struct FixedInserter: SharedResultTextInserter {
    let confirmation: SharedResultInsertionConfirmation

    func insert(
      _ text: String, isStillTarget: @escaping SharedResultInsertionTargetCheck
    ) async -> SharedResultInsertionConfirmation {
      confirmation
    }
  }

  private func coordinator(
    _ confirmation: SharedResultInsertionConfirmation = .confirmed, at seconds: TimeInterval = 1
  ) -> SharedResultInsertionCoordinator {
    let now = createdAt.addingTimeInterval(seconds)
    return SharedResultInsertionCoordinator(
      store: store, inserter: FixedInserter(confirmation: confirmation), receipts: receipts,
      now: { now })
  }

  private func saveReady() async throws {
    try await store.save(
      SharedResult(sessionID: sessionID, text: "明日の会議は10時からです。", createdAt: createdAt),
      expectedRevision: nil)
  }

  @Test("iAC-21: 挿入を確かめた結果の控えを書く")
  func writesReceiptWhenInsertionConfirmed() async throws {
    try await saveReady()

    #expect(try await coordinator().insert(sessionID: sessionID) == .inserted)

    #expect(try await receipts.sessionIDs() == [sessionID])
  }

  @Test("iAC-21: 挿入を確かめられなかったときは書かず、「入っていた」を選んだら書く")
  func writesReceiptOnlyAfterConfirmingInsertion() async throws {
    try await saveReady()

    #expect(try await coordinator(.unknown).insert(sessionID: sessionID) == .insertionUnknown)
    #expect(try await receipts.sessionIDs().isEmpty)

    #expect(try await coordinator(at: 5).confirmInserted(sessionID: sessionID) == .dismissed)
    #expect(try await receipts.sessionIDs() == [sessionID])
  }

  @Test("iAC-21: 「消す」では控えを書かない")
  func discardDoesNotWriteReceipt() async throws {
    try await saveReady()

    #expect(try await coordinator().discard(sessionID: sessionID) == .dismissed)

    #expect(try await receipts.sessionIDs().isEmpty)
  }

  @Test("iAC-21: 控えを渡さない調整役（本体アプリ）は控えを書かない")
  func coordinatorWithoutReceiptsWritesNothing() async throws {
    try await saveReady()
    let mainApp = SharedResultInsertionCoordinator(
      store: store, inserter: FixedInserter(confirmation: .confirmed),
      now: { [createdAt] in createdAt.addingTimeInterval(1) })

    #expect(try await mainApp.insert(sessionID: sessionID) == .inserted)

    #expect(try await receipts.sessionIDs().isEmpty)
  }

  @Test("iOS-IPC-04: 控えはセッションIDだけで本文を持たず、消すと読めなくなる")
  func receiptsHoldOnlySessionIDs() async throws {
    let other = SessionID()
    try await receipts.record(sessionID)
    try await receipts.record(other)
    try await receipts.record(sessionID)

    #expect(try await receipts.sessionIDs() == [sessionID, other])
    let files = try FileManager.default.contentsOfDirectory(
      at: receiptDirectory.url, includingPropertiesForKeys: [.fileSizeKey])
    for file in files {
      #expect(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0)
    }

    try await receipts.remove([sessionID, SessionID()])
    #expect(try await receipts.sessionIDs() == [other])
  }

  @Test("iAC-21: 置き場所がなければ控えは空")
  func emptyWhenDirectoryMissing() async throws {
    #expect(try await receipts.sessionIDs().isEmpty)
  }
}
