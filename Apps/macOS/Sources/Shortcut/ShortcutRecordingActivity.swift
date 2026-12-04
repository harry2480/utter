/// 設定画面・初回セットアップで録音ショートカットを記録している最中か（#390）。
///
/// 記録中に、保存済みの録音ショートカット（右 Option 等）と同じキーを押すと、記録と録音の開始が同時に起きるため、
/// `ShortcutCoordinator` は記録中に録音を始めない。記録中のモニター（`ShortcutRecordingMonitor`）の数を数える。
@MainActor
enum ShortcutRecordingActivity {
  private static var activeCount = 0

  /// 記録中のモニターが1つ以上あるか
  static var isActive: Bool { activeCount > 0 }

  static func begin() {
    activeCount += 1
  }

  static func end() {
    activeCount = max(0, activeCount - 1)
  }
}
