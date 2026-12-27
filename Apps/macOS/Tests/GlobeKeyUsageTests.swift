import Testing

/// 🌐キーのシステムの動作（REC-02）
struct GlobeKeyUsageTests {
  @Test("REC-02: 注意は録音ショートカットが Fn 単独のときだけ出す")
  func warningOnlyForFunctionShortcut() {
    let fn = ModifierOnlyKey.function.combination
    #expect(GlobeKeyUsage.warning(for: .showEmoji, recordingShortcut: fn) != nil)
    #expect(GlobeKeyUsage.warning(for: nil, recordingShortcut: fn) != nil)
    #expect(GlobeKeyUsage.warning(for: .doNothing, recordingShortcut: fn) == nil)
    #expect(
      GlobeKeyUsage.warning(
        for: .showEmoji, recordingShortcut: ModifierOnlyKey.rightOption.combination) == nil)
    #expect(GlobeKeyUsage.warning(for: .showEmoji, recordingShortcut: nil) == nil)
  }
}
