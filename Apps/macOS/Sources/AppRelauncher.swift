import AppKit

/// アプリの再起動。自分は終了し、終わるのを待ってから同じアプリを開き直す。
///
/// 終了の処理（設定の書き込み・Worker の停止など）は、メニューの「終了」と同じ道を通す。
@MainActor
enum AppRelauncher {
  static func relaunch() {
    do {
      let process = makeProcess(
        processID: ProcessInfo.processInfo.processIdentifier, bundlePath: Bundle.main.bundlePath)
      try process.run()
    } catch {
      // 開き直す用意ができなければ、終了したままにならないよう何もしない
      NSSound.beep()
      return
    }
    NSApplication.shared.terminate(nil)
  }

  /// 終了を待って開き直す処理。終了が取りやめになったときのため、10 秒であきらめる
  static func makeProcess(processID: Int32, bundlePath: String) -> Process {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = [
      "-c",
      "i=0; while /bin/kill -0 \"$1\" 2>/dev/null; do i=$((i+1)); [ $i -gt 100 ] && exit 1; "
        + "/bin/sleep 0.1; done; exec /usr/bin/open \"$2\"",
      "utter-relaunch", String(processID), bundlePath,
    ]
    return process
  }
}
