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
        "一般", "音声入力", "文章", "アプリ別", "翻訳", "気軽に聞く", "AIと料金", "プライバシー", "使用量",
      ])
  }
}
