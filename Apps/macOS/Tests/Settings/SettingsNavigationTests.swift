import Testing

/// 設定画面で選んでいるタブ（#316）
@MainActor
struct SettingsNavigationTests {
  @Test("最初は「一般」を開く")
  func startsAtGeneral() {
    #expect(SettingsNavigation().selection == .general)
  }

  @Test("ほかの画面からアプリ別の設定のタブを開ける")
  func showsAppsTab() {
    let navigation = SettingsNavigation()
    navigation.show(.apps)
    #expect(navigation.selection == .apps)
    #expect(SettingsTab.apps.title == "アプリ別の設定")
  }

  @Test("タブの並び順が一覧の並び順")
  func tabs() {
    #expect(
      SettingsTab.allCases.map(\.title) == [
        "一般", "音声入力", "文体と辞書", "整形の実行先と費用", "翻訳", "気軽に聞く", "アプリ別の設定", "プライバシー",
        "使用量",
      ])
  }
}
