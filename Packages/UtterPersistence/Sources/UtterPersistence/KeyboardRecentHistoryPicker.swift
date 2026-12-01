import Foundation
import UtterCore

/// キーボードの「履歴」の入口・一覧・挿入（iOS-HIST-04, iAC-20, #294）。キーボード拡張は画面だけを持ち、判断はここで行う。
///
/// - 入口は、フルアクセスがあり、入力欄に制限がなく（iOS-09）、期限を過ぎていない件が1件以上あるときだけ出す
/// - 一覧は期限を過ぎていない件を新しい順に出す（選ぶ直前にも期限を確かめ直す）
/// - 選んだ件は `SharedResultTextInserter`（`TextDocumentProxyInserter`）で1回だけ入れる。入れている間は次の選択を受けない（連打で二重に入れない）。
///   入ったかを確かめられなくても、自動ではやり直さない（iOS-IPC-03）
/// - ファイルは読むだけで、書き換え・削除しない
@MainActor
public final class KeyboardRecentHistoryPicker {
  /// 選んだ件を入れた結果
  public enum Outcome: Hashable, Sendable {
    /// 入ったことを確かめた
    case inserted
    /// 入れたが、入ったかを確かめられない（やり直さない）
    case unconfirmed
    /// 選んだ時点で期限を過ぎていたため入れなかった
    case expired
    /// 入れている途中のため受け付けなかった（連打）
    case busy
  }

  private let inserter: any SharedResultTextInserter
  /// 入れている途中
  public private(set) var isInserting = false

  public init(inserter: any SharedResultTextInserter) {
    self.inserter = inserter
  }

  /// 入口を出すか
  public static func showsEntry(
    history: KeyboardRecentHistory?, hasFullAccess: Bool,
    restrictions: Set<KeyboardFieldRestriction>, at now: Date
  ) -> Bool {
    hasFullAccess && restrictions.isEmpty
      && !(history?.availableEntries(at: now).isEmpty ?? true)
  }

  /// 一覧に出す件。入口を出さないときは空
  public static func entries(
    history: KeyboardRecentHistory?, hasFullAccess: Bool,
    restrictions: Set<KeyboardFieldRestriction>, at now: Date
  ) -> [KeyboardRecentHistory.Entry] {
    guard hasFullAccess, restrictions.isEmpty else { return [] }
    return history?.availableEntries(at: now) ?? []
  }

  /// 選んだ件を受け付ける。受け付けたら `nil` を返し、入れ終えるまで次の選択を受けない。
  ///
  /// タップを受けた処理の中で同期的に呼ぶ（挿入を待たずに印を立てるため、続けて押されても二重に入れない）。
  /// 受け付けたら、必ず `insert(_:isStillTarget:)` を呼ぶ
  public func accept(_ entry: KeyboardRecentHistory.Entry, at now: Date) -> Outcome? {
    guard !isInserting else { return .busy }
    guard entry.isAvailable(at: now) else { return .expired }
    isInserting = true
    return nil
  }

  /// `accept` で受け付けた件を入れる。入れ終えたら次の選択を受け付ける
  ///
  /// - Parameter isStillTarget: 入れる直前に、選んだときの表示が続いているか（閉じて表示し直していないか）
  public func insert(
    _ entry: KeyboardRecentHistory.Entry,
    isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> Outcome {
    defer { isInserting = false }
    switch await inserter.insert(entry.text, isStillTarget: isStillTarget) {
    case .confirmed: return .inserted
    case .unknown: return .unconfirmed
    }
  }
}
