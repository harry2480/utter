import Testing
import UtterCore
import UtterText

/// 自分の発話を書き換えるための送信内容（iOS-04, AC-06）
struct OwnUtteranceRevisionTests {
  @Test("プライバシー: 送信内容の文字列表現とリフレクションに文章を出さない")
  func doesNotExposeText() throws {
    var consent = ConsentState()
    consent.grant(.transmission(.textRefinement(.claude)))
    let transmission = try OwnUtteranceRevisionTransmission(
      text: "秘密の文章", to: .claude, consent: consent)
    #expect(transmission.text == "秘密の文章")
    #expect(!String(describing: transmission).contains("秘密"))
    #expect(!String(reflecting: transmission).contains("秘密"))
    #expect(String(describing: transmission).contains("textLength: 5"))
    #expect(Mirror(reflecting: transmission).children.map(\.label) == ["description"])
  }
}
