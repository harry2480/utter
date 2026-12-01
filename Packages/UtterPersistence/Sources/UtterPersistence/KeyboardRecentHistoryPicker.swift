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
    /// 入れなかった（入れている途中・期限切れ・入力欄に制限がある・一覧にない）
    case skipped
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

  /// 選んだ件を入れる。入れている途中・期限切れなら入れない
  ///
  /// - Parameters:
  ///   - now: 選んだ時刻。期限を確かめ直す
  ///   - isStillTarget: 入れる直前に、選んだときの表示が続いているか（閉じて表示し直していないか）
  public func insert(
    _ entry: KeyboardRecentHistory.Entry, at now: Date,
    isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> Outcome {
    guard !isInserting, entry.isAvailable(at: now) else { return .skipped }
    isInserting = true
    defer { isInserting = false }
    switch await inserter.insert(entry.text, isStillTarget: isStillTarget) {
    case .confirmed: return .inserted
    case .unknown: return .unconfirmed
    }
  }
}
