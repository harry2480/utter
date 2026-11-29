import Synchronization
import UtterCore

/// 保存先の最新の同意状態を、`Sendable` に読める形で持つ写し（AC-06, #303）。
///
/// `AppSettingsStore` は `UserDefaults` を持つため `Sendable` にせず、1つの隔離領域（`@MainActor` など）から使う。
/// そのため、隔離領域の外で呼ばれるクロージャ（ルーターの `consent:`。予算の予約を待った後、送る直前に呼ばれる）からは
/// 保存先を読み直せない。`AppSettingsStore` が読み込み・保存・初期化のたびにこの写しを書き換え、
/// クロージャはこの写しを読む。予約を待つ間に同意の画面で撤回すると、その保存で写しが変わり、送る直前の確認に反映される。
///
/// 同意状態だけを持つ。秘密情報・発話本文は持たない。
public final class ConsentStateMirror: Sendable {
  private let state = Mutex<ConsentState?>(nil)

  public init() {}

  /// 最後に読み込んだ・保存した同意状態。まだ一度も読み書きしていなければ `nil`
  public var current: ConsentState? {
    state.withLock { $0 }
  }

  /// 写しを書き換える
  public func update(_ consent: ConsentState) {
    state.withLock { $0 = consent }
  }
}
