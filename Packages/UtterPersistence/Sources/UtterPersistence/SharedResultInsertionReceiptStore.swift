import Foundation
import UtterCore

/// キーボードが入力欄へ入れた結果のセッションIDの控え（iOS-HIST-02, iAC-21）。
///
/// 「閉じても録音を続ける」で続けた録音の結果は、移った先が制限のある入力欄だった可能性があるため、利用者が挿入するか
/// 「入っていた」を選ぶまで本体アプリの履歴に残さない。
///
/// 1. 本体アプリは、履歴がオンで、キーボードが離れた録音のときだけ、そのセッションを「待っている」印（`expect`）を書く
/// 2. キーボードは、待っている印のある結果について、挿入を確かめた（または「入っていた」を選んだ）ときだけ控え（`record`）を書く
/// 3. 本体アプリは控えを読んで、待っていた履歴を保存し、印と控えを消す（`remove`）
///
/// 印も控えもセッションIDだけを持ち、本文・音声・入力先を持たない（iOS-IPC-04）。1件を1つの空のファイルにし、
/// 本体アプリとキーボードが同時に書いても互いを上書きしない。App Group を使えないときは使わない。
public actor SharedResultInsertionReceiptStore {
  private let directory: URL
  private let fileProtection: SharedResultFileProtection

  /// App Group のディレクトリを使う。App Group に入れなければ `nil`
  public init?(
    groupIdentifier: String,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    guard
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupIdentifier)
    else {
      return nil
    }
    self.init(
      directory: url.appendingPathComponent("InsertionReceipts"), fileProtection: fileProtection)
  }

  /// 置き場所を指定する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  /// 本体アプリが、挿入を待つセッションの印を書く。同じセッションを書き直しても1件のまま
  public func expect(_ sessionID: SessionID) throws {
    try write(fileURL(for: sessionID, Self.awaitingExtension))
  }

  /// 本体アプリが挿入を待っているセッションか（キーボードが控えを書くかの判断）
  public func isExpected(_ sessionID: SessionID) -> Bool {
    FileManager.default.fileExists(atPath: fileURL(for: sessionID, Self.awaitingExtension).path)
  }

  /// 挿入を待っているセッションの印のセッションID。置き場所がなければ空
  public func expectedSessionIDs() throws -> Set<SessionID> {
    try storedSessionIDs(Self.awaitingExtension)
  }

  /// 入れた結果のセッションIDの控えを書く。同じセッションを書き直しても1件のまま
  public func record(_ sessionID: SessionID) throws {
    try write(fileURL(for: sessionID, Self.fileExtension))
  }

  /// 控えが書かれているか
  public func hasReceipt(_ sessionID: SessionID) -> Bool {
    FileManager.default.fileExists(atPath: fileURL(for: sessionID, Self.fileExtension).path)
  }

  /// 控えだけを消す（待っている印は残す）。書いた後に挿入済みにできなかったときに使う
  public func removeReceipt(_ sessionID: SessionID) throws {
    try removeFile(fileURL(for: sessionID, Self.fileExtension))
  }

  /// 書かれている控えのセッションID。置き場所がなければ空
  public func sessionIDs() throws -> Set<SessionID> {
    try storedSessionIDs(Self.fileExtension)
  }

  private func storedSessionIDs(_ fileExtension: String) throws -> Set<SessionID> {
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return []
    } catch let error as CocoaError where error.code == .fileReadNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
    return Set(
      names.compactMap { name in
        guard name.hasSuffix(fileExtension) else { return nil }
        return UUID(uuidString: String(name.dropLast(fileExtension.count)))
          .map(SessionID.init(rawValue:))
      })
  }

  /// 控えと待っている印を消す。なければ何もしない。1件で失敗しても残りは消し、最後に失敗を投げる
  public func remove(_ sessionIDs: Set<SessionID>) throws {
    var failure: (any Error)?
    for sessionID in sessionIDs {
      for fileExtension in [Self.fileExtension, Self.awaitingExtension] {
        do {
          try removeFile(fileURL(for: sessionID, fileExtension))
        } catch {
          failure = error
        }
      }
    }
    if let failure { throw failure }
  }

  private static let fileExtension = ".inserted"
  private static let awaitingExtension = ".awaiting"

  private func write(_ url: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    do {
      try Data().write(to: url, options: [.atomic, fileProtection.writingOption])
    } catch let error as CocoaError where error.code == .fileWriteNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
  }

  private func removeFile(_ url: URL) throws {
    do {
      try FileManager.default.removeItem(at: url)
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
      return
    }
  }

  private func fileURL(for sessionID: SessionID, _ fileExtension: String) -> URL {
    directory.appendingPathComponent(sessionID.rawValue.uuidString + fileExtension)
  }
}
