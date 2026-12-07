import Foundation
import Testing

@testable import UtterText

struct TextReplacementImportTests {
  /// システム設定のテキスト置換から書き出したファイルと同じ形（`phrase` と `shortcut` の辞書の配列）
  private func exported(_ items: [[String: Any]]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: items, format: .xml, options: 0)
  }

  @Test("TXT-03: 読みがひらがなの項目を、読みつきの辞書語として書き出された順に取り込む")
  func importsHiraganaShortcutsAsTermsWithReadings() throws {
    let data = try exported([
      ["phrase": "畔崎", "shortcut": "くろさき"],
      ["phrase": "大己貴", "shortcut": "おおなむち"],
    ])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(
      imported.terms == [
        try DictionaryTerm("畔崎", reading: "くろさき"),
        try DictionaryTerm("大己貴", reading: "おおなむち"),
      ])
    #expect(imported.skippedNonReadingCount == 0)
    #expect(imported.skippedInvalidCount == 0)
  }

  @Test("TXT-03: 読みがひらがなでない項目（英字の略語・カタカナ）は取り込まず、数だけ数える")
  func skipsNonHiraganaShortcuts() throws {
    let data = try exported([
      ["phrase": "On my way!", "shortcut": "omw"],
      ["phrase": "株式会社", "shortcut": "カブ"],
      ["phrase": "畔崎", "shortcut": "くろさき"],
    ])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(imported.terms.map(\.spelling) == ["畔崎"])
    #expect(imported.skippedNonReadingCount == 2)
  }

  @Test("TXT-03: 表記の前後の空白を除き、空の表記・同じ表記の重複・形の違う項目は取り込まない")
  func skipsEmptyDuplicateAndMalformedItems() throws {
    let data = try exported([
      ["phrase": " 畔崎 ", "shortcut": " くろさき "],
      ["phrase": "畔崎", "shortcut": "あぜさき"],
      ["phrase": "  ", "shortcut": "から"],
      ["phrase": "表記だけ"],
    ])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(imported.terms == [try DictionaryTerm("畔崎", reading: "くろさき")])
    #expect(imported.skippedInvalidCount == 3)
  }

  @Test("TXT-03: 定型文・略語の展開・連絡先とみなす項目は取り込まず、数だけ数える")
  func skipsPhrasesAndContacts() throws {
    let data = try exported([
      ["phrase": "お世話になっております。", "shortcut": "おせ"],
      ["phrase": "ありがとうございます", "shortcut": "あり"],
      ["phrase": "name@example.com", "shortcut": "めあど"],
      ["phrase": "090-1234-5678", "shortcut": "でんわ"],
      ["phrase": "東京都千代田区千代田一丁目一番一号千代田ビル", "shortcut": "じゅうしょ"],
      ["phrase": "一行目\n二行目", "shortcut": "にぎょう"],
      ["phrase": "畔崎", "shortcut": "くろさき"],
      ["phrase": "Swift 6", "shortcut": "すいふと"],
    ])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(imported.terms.map(\.spelling) == ["畔崎", "Swift 6"])
    #expect(imported.skippedPhraseCount == 6)
  }

  @Test("TXT-03: 表記と読みを NFC にそろえて取り込む（結合文字の濁点の読みも読みとして扱う）")
  func normalizesToNFC() throws {
    let decomposedReading = "がっこう".decomposedStringWithCanonicalMapping
    let data = try exported([["phrase": "学校", "shortcut": decomposedReading]])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(imported.terms == [try DictionaryTerm("学校", reading: "がっこう")])
  }

  @Test("TXT-03: property list でない・配列でないファイルは読めないとして扱う")
  func rejectsUnreadableFiles() throws {
    #expect(throws: TextReplacementImportError.unreadable) {
      try TextReplacementImport(propertyList: Data("not a plist".utf8))
    }
    let dictionary = try PropertyListSerialization.data(
      fromPropertyList: ["phrase": "畔崎"], format: .xml, options: 0)
    #expect(throws: TextReplacementImportError.unreadable) {
      try TextReplacementImport(propertyList: dictionary)
    }
  }

  @Test("CLAUDE.md プライバシー: 文字列表現に読みと表記を出さない")
  func descriptionHidesContents() throws {
    let data = try exported([["phrase": "畔崎", "shortcut": "くろさき"]])

    let imported = try TextReplacementImport(propertyList: data)

    #expect(!String(describing: imported).contains("畔崎"))
    #expect(!String(reflecting: imported).contains("くろさき"))
  }
}
