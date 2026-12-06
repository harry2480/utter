import Testing

@testable import UtterPersistence

@Suite("キーボード上の入力方式の選択（iOS-IME-01・07）")
struct KeyboardInputStyleChoiceTests {
  @Test("キーボード上で選んでいなければ、本体アプリの設定を使う")
  func usesAppStyleWithoutChoice() {
    var choice = KeyboardInputStyleChoice()
    #expect(choice.resolve(appStyle: .roman) == .roman)
    #expect(choice.lastSeenAppStyle == .roman)
  }

  @Test("キーボード上で選んだ方式は、本体アプリの設定が変わらない間は次の表示でも使う")
  func keepsKeyboardChoice() {
    var choice = KeyboardInputStyleChoice()
    #expect(choice.resolve(appStyle: .flick) == .flick)
    choice.choose(.roman)
    #expect(choice.resolve(appStyle: .flick) == .roman)
    #expect(choice.resolve(appStyle: .flick) == .roman)
  }

  @Test("本体アプリの設定を後から変えたら、キーボード上の選択を捨ててその設定を使う")
  func appChangeWins() {
    var choice = KeyboardInputStyleChoice()
    _ = choice.resolve(appStyle: .flick)
    choice.choose(.roman)
    _ = choice.resolve(appStyle: .flick)
    #expect(choice.resolve(appStyle: .roman) == .roman)
    #expect(choice.chosenOnKeyboard == nil)
    // 本体アプリでフリックに戻したら、フリックになる
    #expect(choice.resolve(appStyle: .flick) == .flick)
  }

  @Test("本体アプリの設定を変えた後に、またキーボード上で選べる")
  func keyboardChoiceAfterAppChange() {
    var choice = KeyboardInputStyleChoice(chosenOnKeyboard: .roman, lastSeenAppStyle: .flick)
    #expect(choice.resolve(appStyle: .roman) == .roman)
    choice.choose(.flick)
    #expect(choice.resolve(appStyle: .roman) == .flick)
  }

  @Test("本体アプリの設定を読めないときは、キーボード上の選択か既定を使い、覚えている設定を変えない")
  func unreadableKeepsChoice() {
    var choice = KeyboardInputStyleChoice()
    #expect(choice.resolve(appStyle: nil) == .flick)
    choice.choose(.roman)
    #expect(choice.resolve(appStyle: nil) == .roman)
    #expect(choice.lastSeenAppStyle == nil)

    var seen = KeyboardInputStyleChoice(chosenOnKeyboard: .flick, lastSeenAppStyle: .roman)
    #expect(seen.resolve(appStyle: nil) == .flick)
    #expect(seen.lastSeenAppStyle == .roman)
    // 読めない間の既定を「変更」と見なさず、また読めたときに選択を残す
    #expect(seen.resolve(appStyle: .roman) == .flick)
  }

  @Test("初めて本体アプリの設定を読めたときは、それより前のキーボード上の選択を残す")
  func firstReadKeepsChoice() {
    var choice = KeyboardInputStyleChoice(chosenOnKeyboard: .roman)
    #expect(choice.resolve(appStyle: .flick) == .roman)
    #expect(choice.lastSeenAppStyle == .flick)
  }
}
