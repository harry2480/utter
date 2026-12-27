import Carbon.HIToolbox
import Testing
import UtterCore

private func combination(_ text: String) throws -> KeyCombination {
  try #require(ShortcutNotation.parse(text))
}

struct CarbonHotKeySpecTests {
  @Test(
    "REC-02: 登録できない組み合わせを理由つきで返す",
    arguments: [
      ("option", HotKeySpecIssue.modifierOnly),
      ("fn+f5", .functionModifier),
      ("fn", .functionModifier),
      ("cmd+f21", .unsupportedKey),
      ("k", .missingModifier),
      ("shift+space", .missingModifier),
      ("left", .missingModifier),
      ("return", .missingModifier),
      ("kana", .missingModifier),
    ])
  func rejects(_ text: String, _ issue: HotKeySpecIssue) throws {
    #expect(throws: issue) { try CarbonHotKeySpec.make(for: combination(text)).get() }
  }

  @Test("REC-02: RegisterEventHotKey の失敗を競合とそれ以外に分ける")
  func registrationFailures() {
    #expect(
      HotKeyRegistrationFailure(registrationStatus: OSStatus(eventHotKeyExistsErr))
        == .alreadyRegistered)
    #expect(
      HotKeyRegistrationFailure(registrationStatus: OSStatus(eventHotKeyInvalidErr))
        == .rejected(OSStatus(eventHotKeyInvalidErr)))
  }
}
