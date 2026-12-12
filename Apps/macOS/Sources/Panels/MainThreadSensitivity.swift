import Foundation
import UtterCore

/// メインスレッドの外（送信の処理）から、その時点の入力先をメインスレッドで判定する口（ASK-04, #446）。
///
/// 入力先（AX）はメインスレッドでしか読めない。送信の処理（`AIStreamingSender`）は予算の予約を待った後、
/// 送る直前に判定を呼ぶため、その時点の前面を読むにはメインスレッドで判定する。
/// 送信の処理はメインスレッドの外で動くので、メインスレッドを同期で待っても固まらない。
/// メインスレッドから呼ばれたときは、その場で判定する
enum MainThreadSensitivity {
  static func live(
    _ decide: @escaping @MainActor @Sendable () -> SensitiveInputDecision
  ) -> @Sendable () -> SensitiveInputDecision {
    {
      if Thread.isMainThread {
        return MainActor.assumeIsolated { decide() }
      }
      return DispatchQueue.main.sync { MainActor.assumeIsolated { decide() } }
    }
  }
}
