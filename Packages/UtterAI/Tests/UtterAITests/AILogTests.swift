import Foundation
import Testing
import UtterCore

@testable import UtterAI

/// ログに出す文字列（AILog）。本文・URL を出さず、区分・数だけを出す
struct AILogTests {
  @Test("7章: 送信先が返した種類の文字列は、知っている種類だけを残し、それ以外は「不明」にする")
  func tokenAllowsOnlyKnownCodes() {
    #expect(AILog.token("overloaded_error") == "overloaded_error")
    #expect(AILog.token("rate_limit_exceeded") == "rate_limit_exceeded")
    #expect(AILog.token("customer_secret_123") == "不明")
    // ChatGPT のサインインのトークンエンドポイントが返す種類も、本文から読んで知っている種類だけを残す
    let refreshError = Data(#"{"error":{"code":"token_expired"}}"#.utf8)
    #expect(AILog.token(OpenAIAuthClient.tokenErrorCode(refreshError)) == "token_expired")
    let unknown = Data(#"{"error":"customer_secret_123"}"#.utf8)
    #expect(AILog.token(OpenAIAuthClient.tokenErrorCode(unknown)) == "不明")
    #expect(AILog.token("Bad Request: 秘密 <x>") == "不明")
    #expect(AILog.token("秘密の本文") == "不明")
    #expect(AILog.token(nil) == "なし")
  }

  @Test("7章: case 名だけの値は、モジュール名を除いた短い文字列にする")
  func labelStripsModules() {
    #expect(
      AILog.label(CloudTransmission.translation(.claude))
        == "translation(CloudAIProviderKind.claude)")
  }
}
