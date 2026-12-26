import Testing

@testable import UtteriOSKit

/// 設定画面の検索（iOS-10）
struct SettingsSearchTests {
  private let apiKey = SettingsSearchEntry(
    id: 1, title: "API キー", keywords: ["Claude", "保存", "削除"])
  private let input = SettingsSearchEntry(
    id: 2, title: "文字入力（入力方式・ライブ変換・学習）", keywords: ["フリック", "ローマ字", "学習を消す"])

  @Test func emptyQueryMatchesEverything() {
    #expect(apiKey.matches(""))
    #expect(apiKey.matches("   "))
  }

  @Test func matchesTitleAndKeywords() {
    #expect(apiKey.matches("キー"))
    #expect(apiKey.matches("claude"))
    #expect(input.matches("ローマ字"))
    #expect(!input.matches("API"))
  }

  @Test func ignoresCaseWidthKanaAndSpaces() {
    #expect(apiKey.matches("apiきー"))
    #expect(apiKey.matches("ＡＰＩ"))
    #expect(apiKey.matches("api キー"))
    #expect(input.matches("ふりっく"))
  }

  @Test func keepsVoicedMarks() {
    let entry = SettingsSearchEntry(id: 3, title: "バックアップ")
    #expect(!entry.matches("ハック"))
  }

  @Test func everyTermMustMatch() {
    #expect(input.matches("フリック 学習"))
    #expect(!input.matches("フリック 予算"))
  }

  @Test func filteringKeepsOrder() {
    let entries = [apiKey, input, SettingsSearchEntry(id: 3, title: "送信の同意", keywords: ["Claude"])]
    #expect(entries.matching("claude").map(\.id) == [1, 3])
    #expect(entries.matching("").map(\.id) == [1, 2, 3])
  }

  // MARK: - 設定画面の項目と検索の対象の語

  @Test func everyItemHasSearchTerms() {
    #expect(SettingsItem.searchEntries().map(\.id) == SettingsItem.allCases)
    for item in SettingsItem.allCases {
      #expect(!item.title.isEmpty)
      #expect(!item.keywords().isEmpty, "\(item) に検索の対象の語がない")
      #expect(item.searchEntry().matches(item.title))
    }
  }

  @Test func everyItemBelongsToOneGroup() {
    #expect(SettingsGroup.allCases.flatMap(\.items) == SettingsItem.allCases)
  }

  @Test(arguments: SettingsGroup.allCases)
  func groupTitleFindsEveryItemInTheGroup(_ group: SettingsGroup) {
    let found = Set(SettingsItem.searchEntries().matching(group.title).map(\.id))
    #expect(found.isSuperset(of: group.items))
  }

  @Test func claudeFindsEveryRefinementItem() {
    let found = Set(SettingsItem.searchEntries().matching("claude").map(\.id))
    #expect(found.isSuperset(of: SettingsGroup.refinement.items))
    #expect(found.contains(.yen))
  }

  /// その先の画面にある設定の名前で探せる
  @Test(arguments: [
    ("処理系", SettingsItem.refinement),
    ("通貨", .refinement),
    ("トークン", .refinement),
    ("使用量", .refinement),
    ("使用量", .usage),
    ("音声入力の文字数", .usage),
    ("推定費用", .usage),
    ("料金の移り変わり", .usage),
    ("料金の内訳（用途ごと）", .usage),
    ("上限までの残り（目安）", .usage),
    ("更新日", .refinement),
    ("保存期間", .history),
    ("キーフレーズ", .translation),
    ("保持期間", .translation),
    ("訳す先の既定", .translation),
    ("utter で翻訳", .translation),
    ("履歴を出す", .history),
    ("ライブ変換", .keyboardInput),
    ("学習する", .keyboardInput),
    ("閉じても録音を続ける", .standby),
    ("背景の画像", .theme),
    ("送信先", .consent),
    ("モデルを取得", .speech),
    ("ドル", .yen),
    ("文章作成", .consent),
    ("による翻訳", .consent),
    ("compose", .consent),
    ("文章整形", .consent),
    ("認識したまま", .history),
    ("停止後の挿入", .standby),
    ("整形用モデル名", .refinement),
    ("タブの名前", .customTab),
    ("キーに出す文字", .customTab),
    ("着せ替え 名前", .theme),
    ("単価表 入力", .refinement),
    ("単価表 出力", .refinement),
    ("円での表示", .yen),
  ])
  func findsSettingsOnTheNextScreen(_ query: String, _ item: SettingsItem) {
    #expect(SettingsItem.searchEntries().matching(query).map(\.id).contains(item))
  }

  /// ビルドの設定でその先の画面に出ない設定の名前では探せない。項目そのものは名前で探せる
  @Test func excludesSettingsMissingFromTheBuild() {
    let limited = SettingsItem.searchEntries(
      SettingsSearchAvailability(keyboardHistory: false, speechModel: false))
    #expect(!limited.matching("履歴を出す").map(\.id).contains(.history))
    #expect(!limited.matching("モデルを取得").map(\.id).contains(.speech))
    #expect(limited.matching("保存期間").map(\.id).contains(.history))
    #expect(limited.matching("エンジン").map(\.id).contains(.speech))
    #expect(limited.matching("音声認識").map(\.id).contains(.speech))
    #expect(limited.map(\.id) == SettingsItem.allCases)
  }
}
