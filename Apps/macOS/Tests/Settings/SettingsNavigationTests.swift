import Testing

/// 設定画面で選んでいるタブ（#316）
@MainActor
struct SettingsNavigationTests {
  @Test("最初は「一般」を開く")
  func startsAtGeneral() {
    #expect(SettingsNavigation().selection == .general)
  }

  @Test("ほかの画面から「アプリ別」を開ける")
  func showsAppsTab() {
    let navigation = SettingsNavigation()
    navigation.show(.apps)
    #expect(navigation.selection == .apps)
    #expect(SettingsTab.apps.title == "アプリ別")
  }

  @Test("タブの並び順が一覧の並び順")
  func tabs() {
    #expect(
      SettingsTab.allCases.map(\.title) == [
        "一般", "音声入力", "文章", "アプリ別", "翻訳", "気軽に聞く", "AIと料金", "プライバシー",
      ])
  }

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
