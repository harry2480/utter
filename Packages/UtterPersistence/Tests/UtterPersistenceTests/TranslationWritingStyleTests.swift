import Foundation
import Testing

@testable import UtterPersistence

/// 文体を調整（TRN-14）の保存
struct TranslationWritingStyleTests {
  @Test("TRN-14: 既定はオフで、組み込みの5つを非表示にしている")
  func defaults() {
    let settings = TranslationWritingStyleSettings()
    #expect(!settings.isEnabled)
    #expect(settings.selectedStyle == nil)
    #expect(settings.allStyles.count == TranslationWritingStyle.builtIns.count)
    #expect(settings.visibleStyles.count == TranslationWritingStyle.builtIns.count - 5)
    #expect(!settings.visibleStyles.contains { $0.id == "builtin.kansai" })
  }

  @Test("TRN-14: 選んだ文体はオンのときだけ使い、非表示にした・消した文体は選ばない")
  func selection() {
    var settings = TranslationWritingStyleSettings(isEnabled: false, selectedID: "builtin.polite")
    #expect(settings.selectedStyle == nil)
    settings.isEnabled = true
    #expect(settings.selectedStyle?.name == "丁寧")
    settings.setHidden(true, id: "builtin.polite")
    #expect(settings.selectedID == nil)
    settings.setHidden(false, id: "builtin.polite")
    #expect(!settings.isHidden("builtin.polite"))

    let custom = TranslationWritingStyle(name: " 社内 ", instruction: " 社内向けに ")
    let saved = settings.save(custom)
    #expect(saved)
    settings.selectedID = custom.id
    #expect(settings.selectedStyle?.name == "社内")
    #expect(settings.selectedStyle?.instruction == "社内向けに")
    settings.delete(id: custom.id)
    #expect(settings.customStyles.isEmpty)
    #expect(settings.selectedID == nil)
  }

  @Test("TRN-14: 空・上限を超える独自のスタイルと、組み込みの識別子は足さない")
  func rejectsInvalidStyles() {
    var settings = TranslationWritingStyleSettings()
    let empty = settings.save(TranslationWritingStyle(name: "", instruction: "a"))
    let tooLong = settings.save(
      TranslationWritingStyle(
        name: "a",
        instruction: String(
          repeating: "あ", count: TranslationWritingStyle.maxInstructionCharacters + 1)))
    let builtIn = settings.save(
      TranslationWritingStyle(id: "builtin.x", name: "a", instruction: "b"))
    #expect(!empty)
    #expect(!tooLong)
    #expect(!builtIn)
    #expect(settings.customStyles.isEmpty)
  }

  @Test("TRN-14: 保存して読み直せる。読めない独自のスタイルは1つずつ捨て、文字列表現に名前・指示を出さない")
  func roundTrip() throws {
    var preferences = TranslationPreferences()
    preferences.writingStyles.isEnabled = true
    let custom = TranslationWritingStyle(name: "秘密の名前", instruction: "秘密の指示", japaneseOnly: true)
    preferences.writingStyles.save(custom)
    preferences.writingStyles.selectedID = custom.id
    let data = try JSONEncoder().encode(preferences)
    let decoded = try JSONDecoder().decode(TranslationPreferences.self, from: data)
    #expect(decoded.writingStyles == preferences.writingStyles)
    #expect(!String(describing: decoded).contains("秘密"))
    #expect(!String(reflecting: decoded.writingStyles).contains("秘密"))

    let broken = Data(
      #"{"isEnabled":true,"customStyles":[{"id":"a","name":"ok","instruction":"fine","japaneseOnly":false,"color":"gray"},{"id":3}]}"#
        .utf8)
    let lossy = try JSONDecoder().decode(TranslationWritingStyleSettings.self, from: broken)
    #expect(lossy.customStyles.map(\.name) == ["ok"])
    #expect(lossy.hiddenIDs == TranslationWritingStyle.defaultHiddenIDs.sorted())
  }

  @Test("TRN-14: 独自のスタイルの色が読めなくても、名前と指示は残す")
  func decodesUnknownColor() throws {
    let json = Data(
      #"{"id":"x","name":"N","instruction":"I","color":"unknownColor"}"#.utf8)
    let style = try JSONDecoder().decode(TranslationWritingStyle.self, from: json)
    #expect(style.name == "N")
    #expect(style.instruction == "I")
    #expect(style.color == .gray)
    #expect(style.japaneseOnly == false)
  }
}
