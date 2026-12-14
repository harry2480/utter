import Foundation

/// 必要な間だけ動かす繰り返しのタイマー（#469）。止めている間は起床しない。
///
/// Fn＋キーの許可の確認に使う（Fn＋キーを割り当てている間だけ動かす）
@MainActor
final class RepeatingTimer {
  private let interval: TimeInterval
  private let action: @MainActor () -> Void
  private var timer: Timer?

  init(interval: TimeInterval, action: @escaping @MainActor () -> Void) {
    self.interval = interval
    self.action = action
  }

  isolated deinit {
    timer?.invalidate()
  }

  var isRunning: Bool {
    timer != nil
  }

  /// 動かす・止める。同じ状態なら何もしない
  func setRunning(_ running: Bool) {
    if running {
      guard timer == nil else { return }
      let made = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.action() }
      }
      RunLoop.main.add(made, forMode: .common)
      timer = made
    } else {
      timer?.invalidate()
      timer = nil
    }
  }
}
