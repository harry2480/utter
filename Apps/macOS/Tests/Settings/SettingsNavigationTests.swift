import Testing

/// 設定画面で選んでいるタブ（#316）
@MainActor
struct SettingsNavigationTests {
  @Test("最初は録音とショートカットのタブを開く")
  func startsAtRecording() {
    #expect(SettingsNavigation().selection == .recording)
  }

  @Test("ほかの画面からアプリ別の設定のタブを開ける")
  func showsAppsTab() {
    let navigation = SettingsNavigation()
    navigation.show(.apps)
    #expect(navigation.selection == .apps)
    #expect(SettingsTab.apps.title == "アプリ別の設定")
  }

  @Test("タブは設計の6つと「使用量」（#297）・「翻訳」（#441）・「気軽に聞く」（#446）で、並び順が一覧の並び順")
  func tabs() {
    #expect(
      SettingsTab.allCases.map(\.title) == [
        "録音とショートカット", "文体と辞書", "整形の実行先と費用", "翻訳", "気軽に聞く", "アプリ別の設定", "プライバシー", "認識モデルと省電力",
        "使用量",
      ])
  }
}
