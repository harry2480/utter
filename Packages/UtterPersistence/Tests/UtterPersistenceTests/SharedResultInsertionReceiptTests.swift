import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// 入れた結果の控え（iOS-HIST-02, iAC-21）。キーボードは、本体アプリが待っている結果について、挿入を確かめたとき・
/// 「入っていた」を選んだときだけ控えを書き、「消す」・挿入を確かめられなかったとき・待っていない結果では書かない。
/// 控えはセッションIDだけを持つ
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

  /// 本体アプリが待っている結果を保存する
  private func saveReady(expected: Bool = true) async throws {
    if expected { try await receipts.expect(sessionID) }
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

  @Test("iAC-21: 本体アプリが待っていない結果（履歴がオフ・離れていない録音）は、入れても控えを書かない")
  func doesNotWriteReceiptUnlessExpected() async throws {
    try await saveReady(expected: false)

    #expect(try await coordinator().insert(sessionID: sessionID) == .inserted)

    #expect(try await receipts.sessionIDs().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: receiptDirectory.url.path))
  }

  @Test("iAC-21: 「入っていた」で挿入済みにできなければ、書いた控えを消す。前からあった控えは消さない")
  func confirmInsertedRemovesReceiptWhenNotDismissed() async throws {
    try await saveReady()

    // 挿入を待っている（結果不明でない）結果は「入っていた」で挿入済みにしない
    #expect(
      try await coordinator().confirmInserted(sessionID: sessionID) == .notDismissed(.insertable))
    #expect(try await receipts.sessionIDs().isEmpty)

    // 先に挿入を確かめて控えを書いた後、古い画面から「入っていた」を選んでも控えを残す
    #expect(try await coordinator().insert(sessionID: sessionID) == .inserted)
    #expect(try await coordinator().confirmInserted(sessionID: sessionID) == .notFound)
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

    try await receipts.expect(sessionID)
    #expect(try await receipts.expectedSessionIDs() == [sessionID])
    #expect(try await receipts.sessionIDs() == [sessionID, other])

    // 消すと控えも待っている印も消える
    try await receipts.remove([sessionID, SessionID()])
    #expect(try await receipts.sessionIDs() == [other])
    #expect(try await receipts.expectedSessionIDs().isEmpty)
  }

  @Test("iAC-21: 置き場所がなければ控えは空")
  func emptyWhenDirectoryMissing() async throws {
    #expect(try await receipts.sessionIDs().isEmpty)
  }
}
