import Testing

/// 本体ウィンドウの「翻訳」の入口（TRN-14）
struct TranslationEntryStateTests {
  @Test("TRN-14: 翻訳を使う設定なら、翻訳ウィンドウを開くボタンを出す")
  func enabledOffersWindow() {
    let state = TranslationEntryState(isEnabled: true)
    #expect(state.canOpenWindow)
    #expect(state.message.contains("別のウィンドウ"))
  }

  @Test("TRN-14 / TRN-01: 翻訳がオフなら開くボタンを出さず、設定への案内を出す")
  func disabledPointsToSettings() {
    let state = TranslationEntryState(isEnabled: false)
    #expect(!state.canOpenWindow)
    #expect(state.message.contains("設定"))
  }
}
