import Foundation
import Testing

/// アプリの再起動
@MainActor
struct AppRelauncherTests {
  @Test("終了を待つ処理に、プロセス番号とアプリのパスを引数で渡す（空白や記号のあるパスでも壊れない）")
  func passesPathAsArgument() {
    let process = AppRelauncher.makeProcess(processID: 42, bundlePath: "/tmp/my \"apps\"/utter.app")
    #expect(process.executableURL?.path() == "/bin/sh")
    #expect(process.arguments?.suffix(2) == ["42", "/tmp/my \"apps\"/utter.app"])
    #expect(process.arguments?[1].contains("utter.app") == false)
  }
}
