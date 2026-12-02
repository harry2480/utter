import UtterCore
import UtterPersistence

extension ConsentStateMirror {
  /// ルーターの `consent:` に渡す、最新の同意状態を読むクロージャ（AC-06, #347）。
  ///
  /// ルーターは予算の予約を待った後、送る直前にも同意を確かめる。保存先（`AppSettingsStore`）は `Sendable` でなく
  /// 隔離領域の外から読めないため、読み直した値を固定で渡すと予約を待つ間の撤回が反映されない。代わりにこの写しを読む。
  /// 写しが空（まだ読み書きしていない）なら未同意に倒す（iOS の `CloudRefinement.latestConsent` と同じ扱い, #303）
  func latestConsent() -> @Sendable () -> ConsentState {
    { [self] in current ?? ConsentState() }
  }
}
