import Foundation
import Testing
import UtterCore

@testable import UtterAI

/// ログに出す文字列（AILog）。本文・URL を出さず、区分・数だけを出す
struct AILogTests {
  @Test("7章: 送信先が返した種類の文字列は、英小文字・数字・_ だけの40文字までにする")
  func tokenSanitizes() {
    #expect(AILog.token("overloaded_error") == "overloaded_error")
    #expect(AILog.token("Bad Request: 秘密 <x>") == "adequestx")
    #expect(AILog.token("秘密の本文") == "不明")
    #expect(AILog.token(nil) == "なし")
    #expect(AILog.token(String(repeating: "a", count: 100)).count == 40)
  }

  @Test("7章: case 名だけの値は、モジュール名を除いた短い文字列にする")
  func labelStripsModules() {
    #expect(
      AILog.label(CloudTransmission.translation(.claude))
        == "translation(CloudAIProviderKind.claude)")
  }
}
