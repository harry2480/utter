import Foundation
import UtterCore

/// キーボードが入力欄へ入れた結果のセッションIDの控え（iOS-HIST-02, iAC-21）。
///
/// 「閉じても録音を続ける」で続けた録音の結果は、移った先が制限のある入力欄だった可能性があるため、利用者が挿入するか
/// 「入っていた」を選ぶまで本体アプリの履歴に残さない。キーボードは挿入を確かめた（または「入っていた」を選んだ）結果の
/// セッションIDをここに書き、本体アプリはそれを読んで保存を待っていた履歴を保存し、読んだ控えを消す。
///
/// 控えはセッションIDだけを持ち、本文・音声・入力先を持たない（iOS-IPC-04）。1件を1つの空のファイルにし、
/// 本体アプリとキーボードが同時に書いても互いの控えを上書きしない。App Group を使えないときは使わない。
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

  /// 入れた結果のセッションIDを書く。同じセッションを書き直しても1件のまま
  public func record(_ sessionID: SessionID) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    do {
      try Data().write(
        to: fileURL(for: sessionID), options: [.atomic, fileProtection.writingOption])
    } catch let error as CocoaError where error.code == .fileWriteNoPermission {
      throw SharedResultStoreError.fileAccessDenied
    }
  }

  /// 書かれている控えのセッションID。置き場所がなければ空
  public func sessionIDs() throws -> Set<SessionID> {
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
        guard name.hasSuffix(Self.fileExtension) else { return nil }
        return UUID(uuidString: String(name.dropLast(Self.fileExtension.count)))
          .map(SessionID.init(rawValue:))
      })
  }

  /// 控えを消す。なければ何もしない。1件で失敗しても残りは消し、最後に失敗を投げる
  public func remove(_ sessionIDs: Set<SessionID>) throws {
    var failure: (any Error)?
    for sessionID in sessionIDs {
      do {
        try FileManager.default.removeItem(at: fileURL(for: sessionID))
      } catch let error as CocoaError where error.code == .fileNoSuchFile {
        continue
      } catch {
        failure = error
      }
    }
    if let failure { throw failure }
  }

  private static let fileExtension = ".inserted"

  private func fileURL(for sessionID: SessionID) -> URL {
    directory.appendingPathComponent(sessionID.rawValue.uuidString + Self.fileExtension)
  }
}
