import Testing
import UtterCore

@testable import UtterAI

struct LocalBasicRefinerTests {
  private let refiner = LocalBasicRefiner()

  @Test("AI-03: Raw は STT テキストをそのまま返す")
  func rawReturnsText() {
    let request = RefinementRequest(text: "えーと  明日", mode: .raw)

    #expect(refiner.refine(request) == "えーと  明日")
  }

  @Test("AI-03: Natural はフィラーを除いて句読点を補う")
  func natural() {
    let request = RefinementRequest(text: "えーと明日の会議は10時からです", mode: .natural)

    #expect(refiner.refine(request) == "明日の会議は10時からです。")
  }

  @Test("AI-03: Structured は列挙を箇条書きにする")
  func structured() {
    let request = RefinementRequest(text: "まず開きます。次に閉じます", mode: .structured)

    #expect(refiner.refine(request) == "- まず開きます。\n- 次に閉じます。")
  }

  @Test("AI-03: チャットとターミナルでは文末の「。」を補わない", arguments: [RefinementStyle.concise, .command])
  func noSentenceEndForChatAndTerminal(_ style: RefinementStyle) {
    let request = RefinementRequest(text: "えー了解です", mode: .natural, style: style)

    #expect(refiner.refine(request) == "了解です")
  }

  @Test(
    "AI-03: ターミナルではコマンドの記号・空白を変えず、末尾に改行を残さず、Structured でも箇条書きにしない",
    arguments: [
      ("ls -la\n", "ls -la"),
      ("えーと git status", "git status"),
      ("awk -F,", "awk -F,"),
      ("ls um", "ls um"),
      ("echo 'a  b'", "echo 'a  b'"),
      ("cd ~/src、、", "cd ~/src、、"),
      ("まず開きます。次に閉じます", "まず開きます。次に閉じます"),
    ])
  func terminalPreservesCommands(_ input: String, _ expected: String) {
    for mode in [RefinementMode.natural, .structured] {
      let request = RefinementRequest(text: input, mode: mode, style: .command)
      #expect(refiner.refine(request) == expected)
    }
  }

  @Test("AI-03: チャットの Structured は箇条書きにし、文末の「。」は補わない")
  func conciseStructured() {
    let request = RefinementRequest(text: "まず開きます。次に閉じます", mode: .structured, style: .concise)

    #expect(refiner.refine(request) == "- まず開きます。\n- 次に閉じます")
  }

  @Test("AI-03: 辞書語を保護する")
  func protectsDictionaryTerms() {
    let request = RefinementRequest(
      text: "えー Go  と  Rust", mode: .natural, dictionaryTerms: ["Go"])

    #expect(refiner.refine(request) == "Go と Rust")
  }
}
