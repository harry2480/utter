import Testing

/// 本体ウィンドウの画面の切り替え（#306）
@MainActor
struct MainWindowNavigationTests {
  @Test("サイドバーはホーム・辞書・スタイル・翻訳・ペット・設定の順に並ぶ（翻訳は TRN-14）") func sidebarOrder() {
    #expect(
      MainWindowRoute.allCases == [.home, .dictionary, .style, .translation, .pet, .settings])
    #expect(MainWindowRoute.allCases.map(\.title) == ["ホーム", "辞書", "スタイル", "翻訳", "ペット", "設定"])
  }

  @Test("名前とアイコンは画面ごとに異なる") func titlesAndIconsAreUnique() {
    let routes = MainWindowRoute.allCases
    #expect(Set(routes.map(\.title)).count == routes.count)
    #expect(Set(routes.map(\.systemImage)).count == routes.count)
  }

  @Test("アプリを起動して最初に開いたときはホームを選んでいる") func startsAtHome() {
    #expect(MainWindowNavigation().selection == .home)
  }

  @Test("サイドバーで選んだ画面に切り替わる", arguments: MainWindowRoute.allCases)
  func selectSwitchesRoute(route: MainWindowRoute) {
    let navigation = MainWindowNavigation()
    navigation.select(route)
    #expect(navigation.selection == route)
  }

  @Test("選択を外されても今の画面のままにする") func deselectKeepsCurrentRoute() {
    let navigation = MainWindowNavigation()
    navigation.show(.pet)
    navigation.select(nil)
    #expect(navigation.selection == .pet)
  }

  @Test("画面を続けて切り替えると最後に選んだ画面になる") func lastShownRouteWins() {
    let navigation = MainWindowNavigation(selection: .settings)
    navigation.show(.dictionary)
    navigation.show(.style)
    #expect(navigation.selection == .style)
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

  @Test("スタイル画面の「設定で開く」は「設定」の「アプリ別の設定」を出す（#316, #325）")
  func showSettingsWithTab() {
    let navigation = MainWindowNavigation(selection: .style)
    let settings = SettingsNavigation()
    navigation.showSettings(.apps, in: settings)
    #expect(navigation.selection == .settings)
    #expect(settings.selection == .apps)
  }

  @Test("「設定」を出しているときに「設定で開く」を呼んでも、画面はそのままでタブだけ変わる（#325）")
  func showSettingsWhileOnSettings() {
    let navigation = MainWindowNavigation(selection: .settings)
    let settings = SettingsNavigation()
    navigation.showSettings(.apps, in: settings)
    #expect(navigation.selection == .settings)
    #expect(settings.selection == .apps)
  }
}
