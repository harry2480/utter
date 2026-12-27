import Testing
import UtterText

/// Realtime Direct の許可リスト（AC-15）。互換性表の判定前は空で、Debug ビルドの起動引数でだけ足せる。
struct RealtimeDirectAllowlistTests {
  @Test("AC-15: 確認済みのアプリはまだなく、既定では全アプリで使えない")
  func verifiedIsEmpty() {
    #expect(RealtimeDirectAllowlist.verified.apps.isEmpty)
    #expect(RealtimeDirectAllowlist.verified.support(for: "com.apple.TextEdit") == .unsupported)
    #expect(RealtimeDirectAllowlist.verified.support(for: nil) == .unsupported)
    #expect(RealtimeDirectAllowlist.launchConfigured(arguments: ["utter"]) == .verified)
  }
}
