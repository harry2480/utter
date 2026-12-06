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
}
