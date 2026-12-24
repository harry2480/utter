import Testing

/// 「設定を探す」
@MainActor
struct SettingsSearchTests {
  @Test("名前・見出し・別の言い方のどれでも見つかる")
  func matchesTitleSectionAndKeywords() {
    #expect(SettingsSearchItem.matching("効果音").map(\.title) == ["効果音を鳴らす"])
    #expect(SettingsSearchItem.matching("ショートカット").count == 4)
    #expect(SettingsSearchItem.matching("除外").map(\.title) == ["utter を使わないアプリ"])
  }

  @Test("大文字・小文字と全角・半角を区別しない")
  func ignoresCaseAndWidth() {
    let expected = SettingsSearchItem.matching("Claude")
    #expect(!expected.isEmpty)
    #expect(SettingsSearchItem.matching("ｃｌａｕｄｅ") == expected)
  }

  @Test("空白で区切った語をすべて含むものだけを出す")
  func requiresAllWords() {
    #expect(SettingsSearchItem.matching("翻訳　履歴").map(\.title) == ["翻訳の履歴を残す", "翻訳と質問の履歴"])
    #expect(SettingsSearchItem.matching("  ").isEmpty)
    #expect(SettingsSearchItem.matching("ありえない言葉").isEmpty)
  }

  @Test("どの分類にも項目があり、同じ項目を2つ置かない")
  func coversEveryTab() {
    #expect(Set(SettingsSearchItem.all.map(\.tab)) == Set(SettingsTab.allCases))
    #expect(Set(SettingsSearchItem.all).count == SettingsSearchItem.all.count)
  }

  @Test("音声認識モデルのまとまりを出していないときは、その項目を出さない")
  func hidesSpeechModel() {
    #expect(SettingsSearchItem.matching("ダウンロード").count == 1)
    #expect(SettingsSearchItem.matching("ダウンロード", hasSpeechModel: false).isEmpty)
  }

  @Test("探し始めたら、前に選んだまとまりを忘れる")
  func forgetsSectionWhenSearchingAgain() throws {
    let navigation = SettingsNavigation()
    navigation.show(try #require(SettingsSearchItem.all.first))
    #expect(navigation.section != nil)
    navigation.searchText = "履"
    navigation.searchText = ""
    #expect(navigation.section == nil)
  }

  @Test("見つけた項目を選ぶと、その分類とまとまりを開いて検索を終える")
  func opensItem() throws {
    let navigation = SettingsNavigation()
    navigation.searchText = "効果音"
    #expect(navigation.isSearching)
    navigation.show(try #require(SettingsSearchItem.matching("効果音").first))
    #expect(navigation.selection == .general)
    #expect(navigation.section == "録音表示")
    #expect(!navigation.isSearching)

    navigation.show(.text)
    #expect(navigation.section == nil)
  }

  @Test("結果は画面の順に並ぶ")
  func followsScreenOrder() {
    #expect(
      SettingsSearchItem.matching("音声認識モデル").map(\.section) == ["音声認識モデル", "次の録音への備え"])
    let text = SettingsSearchItem.all.filter { $0.tab == .text }.map(\.section)
    #expect(text == ["文体", "文章を整える場所", "記号の名前", "辞書"])
  }

  @Test("開くのを待つ間に別の項目を選ぶと、後から選んだほうを開く")
  func opensLastSelection() async throws {
    let navigation = SettingsNavigation()
    navigation.searchText = "API キー"
    let claude = try #require(SettingsSearchItem.all.first { $0.title == "Claude API キー" })
    let openAI = try #require(SettingsSearchItem.all.first { $0.title == "OpenAI API キー" })
    await navigation.show(claude) { await navigation.show(openAI) {} }
    #expect(navigation.section == openAI.section)
  }

  @Test("開くのを待つ間に設定を離れて同じ言葉を打ち直しても、前の項目へ移らない")
  func ignoresSelectionBeforeLeaving() async throws {
    let navigation = SettingsNavigation()
    navigation.searchText = "効果音"
    let item = try #require(SettingsSearchItem.matching("効果音").first)
    await navigation.show(item) {
      navigation.screenDisappeared()
      navigation.searchText = "効果音"
    }
    #expect(navigation.isSearching)
    #expect(navigation.section == nil)
  }
}
