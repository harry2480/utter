import Foundation
import Testing
import UtterAI
import UtterCore

@testable import CloudRefinementEval

@Suite("引数の解釈")
struct EvalOptionsTests {
  private static let required = [
    "cloud-refinement-eval", "--set", "local-basic-filler", "--output", "/tmp/out.json",
    "--model", "model-x", "--input-price", "1", "--output-price", "5.5", "--max-cost", "0.8",
    "--max-requests", "80",
  ]

  private func parse(_ arguments: [String]) throws(EvalOptionsError) -> EvalOptions {
    guard case .run(let options) = try EvalOptions.parse(arguments) else {
      Issue.record("help になった")
      return EvalOptions(
        source: .file(""), output: "", model: "", inputPricePerMillionTokens: 0,
        outputPricePerMillionTokens: 0, maxCost: 0, maxRequests: 0)
    }
    return options
  }

  @Test("必須の引数だけなら、既定は dry-run・アプリと同じ最大トークン数と上限時間・環境変数のキー")
  func defaults() throws {
    let options = try parse(Self.required)

    #expect(options.source == .builtIn(.localBasicFiller))
    #expect(options.model == "model-x")
    #expect(options.inputPricePerMillionTokens == 1)
    #expect(options.outputPricePerMillionTokens == Decimal(string: "5.5"))
    #expect(options.maxCost == Decimal(string: "0.8"))
    #expect(options.maxRequests == 80)
    #expect(options.currency == "USD")
    #expect(options.confirmed == false)
    #expect(options.maxOutputTokens == 4096)
    #expect(options.timeoutSeconds == 10)
    #expect(options.mode == .natural)
    #expect(options.style == .standard)
    #expect(options.text == .reference)
    #expect(options.apiKeySource == .environment("ANTHROPIC_API_KEY"))
  }

  @Test("既定値がアプリの値と一致する")
  func defaultsMatchApp() throws {
    let configuration = try ClaudeProvider.Configuration(model: "model-x")
    #expect(EvalOptions.defaultMaxOutputTokens == configuration.maxTokens)
    #expect(.seconds(EvalOptions.defaultTimeoutSeconds) == RefinementRouter.defaultTimeout)
  }

  @Test("--yes で送る。そのほかのオプションを読む")
  func optionalValues() throws {
    let options = try parse(
      Self.required + [
        "--yes", "--mode", "structured", "--style", "technical", "--dictionary-term", "SwiftUI",
        "--dictionary-term", "Xcode", "--text", "stt-output", "--max-output-tokens", "512",
        "--timeout", "20", "--currency", "JPY", "--keychain-service", "utter-eval",
      ])

    #expect(options.confirmed)
    #expect(options.mode == .structured)
    #expect(options.style == .technical)
    #expect(options.dictionaryTerms == ["SwiftUI", "Xcode"])
    #expect(options.text == .sttOutput)
    #expect(options.maxOutputTokens == 512)
    #expect(options.timeoutSeconds == 20)
    #expect(options.currency == "JPY")
    #expect(options.apiKeySource == .keychain(service: "utter-eval", account: "claude-api-key"))
  }

  @Test("--help")
  func help() throws {
    #expect(try EvalOptions.parse(["cloud-refinement-eval", "--help"]) == .help)
    #expect(try EvalOptions.parse(Self.required + ["-h"]) == .help)
  }

  @Test(
    "上限・単価・出力先・モデルは必須",
    arguments: [
      "--output", "--model", "--input-price", "--output-price", "--max-cost", "--max-requests",
    ]
  )
  func requiredOptions(_ option: String) {
    var arguments = Self.required
    let index = arguments.firstIndex(of: option)!
    arguments.removeSubrange(index...index + 1)

    #expect(throws: EvalOptionsError.missingRequired(option)) { try EvalOptions.parse(arguments) }
  }

  @Test("評価セットはどちらか1つ")
  func source() {
    var withoutSet = Self.required
    withoutSet.removeSubrange(1...2)
    #expect(throws: EvalOptionsError.missingRequired("--set または --input")) {
      try EvalOptions.parse(withoutSet)
    }
    #expect(throws: EvalOptionsError.conflicting("--set", "--input")) {
      try EvalOptions.parse(Self.required + ["--input", "set.json"])
    }
    #expect(throws: EvalOptionsError.invalidValue("--set")) {
      try EvalOptions.parse(["x", "--set", "unknown"] + Self.required.dropFirst(3))
    }
  }

  @Test(
    "数は 0 以上の10進数だけ。上限は 0 より大きい",
    arguments: [
      ("--max-cost", "0"), ("--max-cost", "-1"), ("--max-cost", "1e3"), ("--max-cost", "1,000"),
      ("--input-price", "abc"), ("--output-price", " 1"), ("--input-price", "0"),
      ("--output-price", "0.0"), ("--max-requests", "0"),
      ("--max-requests", "1.5"), ("--max-requests", "+3"), ("--max-output-tokens", "0"),
      ("--timeout", "-5"),
    ])
  func invalidNumbers(_ option: String, _ value: String) {
    var arguments = Self.required
    if let index = arguments.firstIndex(of: option) {
      arguments[index + 1] = value
    } else {
      arguments += [option, value]
    }
    #expect(throws: EvalOptionsError.invalidValue(option)) { try EvalOptions.parse(arguments) }
  }

  @Test("Raw は整形しないため受け付けない。文体は名前で選ぶ")
  func modeAndStyle() throws {
    #expect(throws: EvalOptionsError.invalidValue("--mode")) {
      try EvalOptions.parse(Self.required + ["--mode", "raw"])
    }
    #expect(throws: EvalOptionsError.invalidValue("--style")) {
      try EvalOptions.parse(Self.required + ["--style", "casual"])
    }
    for style in RefinementStyle.allCases {
      #expect(try parse(Self.required + ["--style", "\(style)"]).style == style)
    }
  }

  @Test("キーの読み出し元は1つ")
  func apiKeySource() throws {
    #expect(throws: EvalOptionsError.conflicting("--api-key-env", "--keychain-service")) {
      try EvalOptions.parse(Self.required + ["--api-key-env", "KEY", "--keychain-service", "s"])
    }
    #expect(throws: EvalOptionsError.conflicting("--keychain-account", "--api-key-env")) {
      try EvalOptions.parse(Self.required + ["--keychain-account", "a"])
    }
    #expect(
      try parse(Self.required + ["--api-key-env", "MY_KEY"]).apiKeySource == .environment("MY_KEY"))
    #expect(
      try parse(Self.required + ["--keychain-service", "s", "--keychain-account", "a"]).apiKeySource
        == .keychain(service: "s", account: "a"))
  }

  @Test(
    "キーの読み出し元の名前・通貨は形を限る（API キーそのものを渡しても表示しない）",
    arguments: [
      ("--api-key-env", "sk-ant-api03-not-a-real-key"), ("--api-key-env", "1KEY"),
      ("--api-key-env", "MY KEY"), ("--keychain-service", "service name"),
      ("--keychain-service", String(repeating: "a", count: 65)), ("--currency", "US$"),
      ("--currency", "USDT"),
    ])
  func restrictsDisplayedNames(_ option: String, _ value: String) {
    #expect(throws: EvalOptionsError.invalidValue(option)) {
      try EvalOptions.parse(Self.required + [option, value])
    }
  }

  @Test("キーチェーンのアカウント名も形を限る")
  func restrictsKeychainAccount() {
    #expect(throws: EvalOptionsError.invalidValue("--keychain-account")) {
      try EvalOptions.parse(
        Self.required + ["--keychain-service", "svc", "--keychain-account", "sk-ant-api03/xyz"])
    }
  }

  @Test("不明な引数・重複・値の欠け")
  func malformed() {
    #expect(throws: EvalOptionsError.unknownOption("--api-key")) {
      try EvalOptions.parse(Self.required + ["--api-key", "secret"])
    }
    #expect(throws: EvalOptionsError.unexpectedArgument) {
      try EvalOptions.parse(Self.required + ["sk-secret-value"])
    }
    #expect(throws: EvalOptionsError.unexpectedArgument) {
      try EvalOptions.parse(Self.required + ["--sk_Secret"])
    }
    #expect(throws: EvalOptionsError.duplicate("--model")) {
      try EvalOptions.parse(Self.required + ["--model", "other"])
    }
    #expect(throws: EvalOptionsError.duplicate("--yes")) {
      try EvalOptions.parse(Self.required + ["--yes", "--yes"])
    }
    #expect(throws: EvalOptionsError.missingValue("--timeout")) {
      try EvalOptions.parse(Self.required + ["--timeout"])
    }
  }

  @Test("誤りの文言に値を含めない")
  func messagesDoNotEchoValues() {
    do {
      _ = try EvalOptions.parse(Self.required + ["--api-key", "sk-secret-value"])
      Issue.record("誤りにならない")
    } catch {
      #expect(!error.message.contains("sk-secret-value"))
    }
    do {
      _ = try EvalOptions.parse(Self.required + ["--timeout", "sk-secret-value"])
      Issue.record("誤りにならない")
    } catch {
      #expect(!error.message.contains("sk-secret-value"))
    }
  }
}
