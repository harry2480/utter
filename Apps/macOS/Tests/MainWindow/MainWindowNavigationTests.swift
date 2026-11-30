import Testing

/// 本体ウィンドウの画面の切り替え（#306）
@MainActor
struct MainWindowNavigationTests {
  @Test func サイドバーはホーム・辞書・スタイル・ペット・設定の順に並ぶ() {
    #expect(MainWindowRoute.allCases == [.home, .dictionary, .style, .pet, .settings])
    #expect(MainWindowRoute.allCases.map(\.title) == ["ホーム", "辞書", "スタイル", "ペット", "設定"])
  }

  @Test func 名前とアイコンは画面ごとに異なる() {
    let routes = MainWindowRoute.allCases
    #expect(Set(routes.map(\.title)).count == routes.count)
    #expect(Set(routes.map(\.systemImage)).count == routes.count)
  }

  @Test func 開いた直後はホームを選んでいる() {
    #expect(MainWindowNavigation().selection == .home)
  }

  @Test(arguments: MainWindowRoute.allCases)
  func サイドバーで選んだ画面に切り替わる(route: MainWindowRoute) {
    let navigation = MainWindowNavigation()
    navigation.select(route)
    #expect(navigation.selection == route)
  }

  @Test func 選択を外されても今の画面のままにする() {
    let navigation = MainWindowNavigation()
    navigation.show(.pet)
    navigation.select(nil)
    #expect(navigation.selection == .pet)
  }

  @Test func 画面を続けて切り替えると最後に選んだ画面になる() {
    let navigation = MainWindowNavigation(selection: .settings)
    navigation.show(.dictionary)
    navigation.show(.style)
    #expect(navigation.selection == .style)
  }
}
