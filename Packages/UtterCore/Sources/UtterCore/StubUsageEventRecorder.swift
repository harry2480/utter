/// テスト用の統計の記録の口（AI-08）。受け取った記録をメモリに残すだけで、保存も送信もしない
public actor StubUsageEventRecorder: UsageEventRecording {
  /// 受け取った記録。古い順
  public private(set) var events: [UsageEvent] = []

  public init() {}

  public func record(_ event: UsageEvent) {
    events.append(event)
  }
}
