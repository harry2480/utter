/// 設定画面・初回セットアップで録音ショートカットを記録している最中か（#390）。
///
/// 記録中に、保存済みの録音ショートカット（右 Option 等）と同じキーを押すと、記録と録音の開始が同時に起きるため、
/// `ShortcutCoordinator` は記録中に録音を始めない。記録中のモニター（`ShortcutRecordingMonitor`）の数を数える。
@MainActor
enum ShortcutRecordingActivity {
  private static var activeCount = 0
  /// 最後に始めた記録をやめる処理。もう終わっていれば、呼んでも何も起きない
  private static var stopLatest: (@MainActor () -> Void)?

  /// 記録中のモニターが1つ以上あるか
  static var isActive: Bool { activeCount > 0 }

  /// 記録を始める。設定の「一般」にはショートカットの行が並ぶため、別の行が記録中なら先にやめさせ、
  /// 押したキーが前の行に入らないようにする
  static func begin(stop: @escaping @MainActor () -> Void) {
    let stopPrevious = stopLatest
    stopLatest = nil
    stopPrevious?()
    activeCount += 1
    stopLatest = stop
  }

  static func end() {
    activeCount = max(0, activeCount - 1)
  }
}
