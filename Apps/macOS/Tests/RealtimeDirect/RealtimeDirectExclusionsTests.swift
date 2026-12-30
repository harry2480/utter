import Testing

/// Realtime Direct の除外リスト（AC-15）。
struct RealtimeDirectExclusionsTests {
  @Test("AC-15: リストにないアプリは除外しない。特定できないアプリは除外する")
  func allowsUnlistedApps() {
    #expect(!RealtimeDirectExclusions.known.excludes("com.apple.TextEdit"))
    #expect(RealtimeDirectExclusions.known.excludes(nil))
    #expect(RealtimeDirectExclusions.known.excludes("com.microsoft.VSCode"))
  }

  @Test("AC-15: リストに入れたアプリだけを、大文字・小文字を区別せずに除外する")
  func excludesListedApps() {
    let exclusions = RealtimeDirectExclusions(apps: ["com.example.Editor"])
    #expect(exclusions.excludes("com.example.editor"))
    #expect(exclusions.excludes("COM.example.Editor"))
    #expect(!exclusions.excludes("com.example.other"))
  }
}
