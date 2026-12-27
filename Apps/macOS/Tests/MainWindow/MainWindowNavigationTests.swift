import Testing

/// 本体ウィンドウの画面の切り替え（#306）
@MainActor
struct MainWindowNavigationTests {
  @Test("サイドバーで選んだ画面に切り替わり、選択を外されても今の画面のままにする") func deselectKeepsCurrentRoute() {
    let navigation = MainWindowNavigation()
    navigation.select(.pet)
    #expect(navigation.selection == .pet)
    navigation.select(nil)
    #expect(navigation.selection == .pet)
  }

  @Test("⌘,・メニューの「設定…」は「設定」を出し、タブは前に選んでいたもののまま（#325）")
  func showSettingsKeepsTab() {
    let navigation = MainWindowNavigation(selection: .dictionary)
    let settings = SettingsNavigation()
    settings.show(.privacy)
    navigation.showSettings(in: settings)
    #expect(navigation.selection == .settings)
    #expect(settings.selection == .privacy)
  }

  @Test("文体の画面の「設定で開く」は「設定」の「アプリ別」を出す（#316, #325）")
  func showSettingsWithTab() {
    let navigation = MainWindowNavigation(selection: .style)
    let settings = SettingsNavigation()
    navigation.showSettings(.apps, in: settings)
    #expect(navigation.selection == .settings)
    #expect(settings.selection == .apps)
  }
}
