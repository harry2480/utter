import Testing
import UtterCore
import UtterText

@testable import UtterAI

struct RefinementRequestTests {
  @Test("CTX-03: 入力は STT テキスト・整形モード・スタイル区分・辞書語とその読み・カスタム指示と本文の中の保護する語だけを持つ")
  func holdsOnlyAllowedContext() {
    // customMirror は手書きのため、実際の格納項目はサイズで検査する。
    // 文字列や配列などの追加は検出できるが、隙間に収まる小さな型は検出できない。
    #expect(
      MemoryLayout<RefinementRequest>.size
        == MemoryLayout<
          (String, RefinementMode, RefinementStyle, [String], [String: String], [String], String?)
        >.size
    )
  }

  @Test("CTX-03: リフレクションに出す項目は許可された文脈だけ")
  func reflectsOnlyAllowedContext() {
    let request = RefinementRequest(
      text: "本文", mode: .structured, style: .technical, dictionaryTerms: ["SwiftUI"])

    let labels = Mirror(reflecting: request).children.compactMap(\.label)
    #expect(
      labels == [
        "mode", "style", "length", "dictionaryTerms", "termReadings", "protectedTerms",
        "customInstructionLength",
      ])
  }

  @Test("CTX-03: スタイル区分の既定は standard、辞書語の既定は空")
  func defaultsToStandardStyleWithoutTerms() {
    let request = RefinementRequest(text: "本文", mode: .raw)

    #expect(request.style == .standard)
    #expect(request.dictionaryTerms.isEmpty)
  }

  @Test("CTX-03: 文字列表現に発話本文と辞書語を含めない")
  func redactsTextAndTerms() {
    let request = RefinementRequest(
      text: "秘密の発話内容", mode: .natural, style: .concise, dictionaryTerms: ["社外秘プロジェクト"])
    let outputs = [
      String(describing: request),
      String(reflecting: request),
      String(describing: Mirror(reflecting: request).children.map(\.value)),
    ]

    for output in outputs {
      #expect(!output.contains("秘密の発話内容"))
      #expect(!output.contains("社外秘プロジェクト"))
    }
    #expect(String(describing: request).contains("length: 7"))
    #expect(String(describing: request).contains("dictionaryTerms: 1"))
  }

  @Test("AI-06: 応答の文字列表現に整形後の本文を含めない")
  func redactsResponseText() {
    let usage = TokenUsage(inputTokens: 3, outputTokens: 4)
    let responses = [
      RefinementResponse(text: "秘密の整形結果", usage: usage),
      RefinementResponse(text: "秘密の整形結果"),
    ]

    for response in responses {
      let outputs = [
        String(describing: response),
        String(reflecting: response),
        String(describing: Mirror(reflecting: response).children.map(\.value)),
      ]
      for output in outputs {
        #expect(!output.contains("秘密の整形結果"))
      }
      #expect(String(describing: response).contains("length: 7"))
    }
  }

  @Test("AI-06: エラーは入力テキストを関連値に持たない", arguments: AIProviderError.allCases)
  func errorDescriptionsHaveNoInput(_ error: AIProviderError) {
    // ケースは関連値を持たないため、入力テキストを含めようがないことを確認する。
    #expect(Mirror(reflecting: error).children.isEmpty)
  }

  @Test("AI-06: 失敗の種類を別々のケースとして区別する")
  func distinguishesFailureKinds() {
    #expect(
      Set(AIProviderError.allCases) == [
        .timeout, .authenticationExpired, .quotaExceeded, .budgetExceeded, .budgetUnverifiable,
        .networkUnavailable, .invalidResponse, .cancelled,
      ])
  }

  @Test("#298: カスタム指示は前後の空白を除き、空なら持たず、上限の文字数で切る")
  func customInstructionIsNormalized() {
    #expect(
      RefinementRequest(text: "本文", mode: .natural, customInstruction: "  \n").customInstruction
        == nil)
    #expect(
      RefinementRequest(text: "本文", mode: .natural, customInstruction: " 句点を付ける ")
        .customInstruction == "句点を付ける")
    let long = String(repeating: "あ", count: RefinementRequest.maximumCustomInstructionLength + 10)
    #expect(
      RefinementRequest(text: "本文", mode: .natural, customInstruction: long).customInstruction?
        .count == RefinementRequest.maximumCustomInstructionLength)
    #expect(
      !String(describing: RefinementRequest(text: "本文", mode: .natural, customInstruction: "秘密の指示"))
        .contains("秘密"))
  }

  @Test("#298: 整形の入力を組み立てる側の文字列表現に、カスタム指示と辞書の語・置換を含めない")
  func redactsPreparer() throws {
    let dictionary = try UserDictionary(
      terms: [DictionaryTerm("社外秘プロジェクト")],
      rules: [ReplacementRule(pattern: "ひみつのよみ", replacement: "秘密の書き")])
    let preparer = RefinementRequestPreparer(
      dictionary: dictionary, customInstruction: "秘密の指示")
    let outputs = [
      String(describing: preparer),
      String(reflecting: preparer),
      String(describing: Mirror(reflecting: preparer).children.map(\.value)),
    ]
    for output in outputs {
      #expect(!output.contains("秘密"))
      #expect(!output.contains("社外秘"))
      #expect(!output.contains("ひみつ"))
    }
    #expect(String(describing: preparer).contains("customInstructionLength: 5"))
    #expect(String(describing: preparer).contains("dictionaryTerms: 1"))
    #expect(
      Mirror(reflecting: preparer).children.compactMap(\.label) == [
        "dictionaryTerms", "replacementRules", "customInstructionLength",
      ])
  }

  @Test("#298: カスタム指示は区切りの中に入れ、整形の規則より優先しないと伝える。なければ入れない")
  func customInstructionInPrompt() throws {
    let builder = RefinementPromptBuilder(makeNonce: { "n0nce" })
    let prompt = try #require(
      builder.build(RefinementRequest(text: "本文", mode: .natural, customInstruction: "句点を付ける")))
    #expect(prompt.user.contains("<preferences-n0nce>\n句点を付ける\n</preferences-n0nce>"))
    #expect(prompt.system.contains("反しない範囲でだけ従う"))
    let plain = try #require(builder.build(RefinementRequest(text: "本文", mode: .natural)))
    #expect(!plain.user.contains("preferences"))
  }

  @Test("#298: 準備した入力にカスタム指示を添える。Raw では添えない")
  func preparerAddsCustomInstruction() {
    let preparer = RefinementRequestPreparer(dictionary: nil, customInstruction: "句点を付ける")
    #expect(preparer.prepare(transcript: "本文", mode: .natural).customInstruction == "句点を付ける")
    #expect(preparer.prepare(transcript: "本文", mode: .raw).customInstruction == nil)
  }
}
