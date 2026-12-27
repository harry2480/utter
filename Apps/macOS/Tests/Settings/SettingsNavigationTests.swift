import Testing

/// 設定画面で選んでいるタブ（#316）
@MainActor
struct SettingsNavigationTests {
  @Test("AC-06: 「送信の許可を開く」は、使用量を読み終えてから「Claude へ送ってよいもの」の場所を出す")
  func showClaudeConsentAfterPreparing() async {
    let navigation = SettingsNavigation()
    await navigation.showClaudeConsent {
      #expect(navigation.selection == .ai)
      #expect(navigation.section == nil)
    }
    #expect(navigation.section == SettingsNavigation.claudeConsentSection)
  }

  @Test("AC-06: 読む間にほかのタブを選んだら、送信の許可の場所へ送らない")
  func showClaudeConsentYieldsToOtherTab() async {
    let navigation = SettingsNavigation()
    await navigation.showClaudeConsent { navigation.show(.privacy) }
    #expect(navigation.selection == .privacy)
    #expect(navigation.section == nil)
  }
}
