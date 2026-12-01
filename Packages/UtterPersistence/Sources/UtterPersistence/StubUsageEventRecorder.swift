import Synchronization
import UtterCore

/// テスト用の統計の記録の口（AI-08）。受け取った記録をメモリに残すだけで、保存も送信もしない。
///
/// 記録の口は同期で受け取るため、呼び出しから戻った時点で `events` に入っている
public final class StubUsageEventRecorder: UsageEventRecording {
  private let received = Mutex<[UsageEvent]>([])

  public init() {}

  /// 受け取った記録。古い順
  public var events: [UsageEvent] {
    received.withLock { $0 }
  }

  public func record(_ event: UsageEvent) {
    received.withLock { $0.append(event) }
  }
}
