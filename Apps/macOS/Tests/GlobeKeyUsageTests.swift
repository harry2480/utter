import Testing

/// 🌐キーのシステムの動作（REC-02）
struct GlobeKeyUsageTests {
  @Test("REC-02: 保存値から🌐キーの動作を読む。値がない・知らない値は分からない扱い")
  func storedValue() {
    #expect(GlobeKeyUsage(storedValue: 0) == .doNothing)
    #expect(GlobeKeyUsage(storedValue: 1) == .changeInputSource)
    #expect(GlobeKeyUsage(storedValue: 2) == .showEmoji)
    #expect(GlobeKeyUsage(storedValue: 3) == .startDictation)
    #expect(GlobeKeyUsage(storedValue: nil) == nil)
    #expect(GlobeKeyUsage(storedValue: 9) == nil)
    #expect(GlobeKeyUsage(storedValue: "1") == nil)
  }

  @Test("REC-02: 「何もしない」のときだけ、Fn 単独の注意を出さない")
  func warning() throws {
    #expect(GlobeKeyUsage.warning(for: .doNothing) == nil)
    let inputSource = try #require(GlobeKeyUsage.warning(for: .changeInputSource))
    #expect(inputSource.contains("入力ソースを変更"))
    #expect(inputSource.contains("何もしない"))
    #expect(GlobeKeyUsage.warning(for: .showEmoji) != nil)
    #expect(GlobeKeyUsage.warning(for: .startDictation) != nil)
    // 読めないときは今の設定を言い切らず、確かめるよう案内する
    let unknown = try #require(GlobeKeyUsage.warning(for: nil))
    #expect(unknown.contains("確かめ"))
    #expect(unknown.contains("何もしない"))
  }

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
