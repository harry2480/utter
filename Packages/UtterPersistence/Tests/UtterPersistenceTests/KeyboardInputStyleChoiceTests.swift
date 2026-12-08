import Foundation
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

  @Test("本体アプリで別の値を選ぶと識別子が変わり、キーボード上の選択を捨てる")
  func appChangeIDWins() {
    let first = UUID()
    var choice = KeyboardInputStyleChoice()
    #expect(choice.resolve(appStyle: .flick, appChangeID: first) == .flick)
    choice.choose(.roman)
    #expect(choice.resolve(appStyle: .flick, appChangeID: first) == .roman)
    #expect(choice.resolve(appStyle: .roman, appChangeID: UUID()) == .roman)
    #expect(choice.chosenOnKeyboard == nil)
  }

  @Test("キーボードで別の方式を選んだ後に、本体アプリで今の値を選び直すと本体アプリの設定を使う")
  func reselectingSameAppValueWins() {
    let first = UUID()
    var choice = KeyboardInputStyleChoice()
    _ = choice.resolve(appStyle: .flick, appChangeID: first)
    choice.choose(.roman)
    #expect(choice.resolve(appStyle: .flick, appChangeID: first) == .roman)
    // 値はフリックのままだが、選び直したので識別子が変わる
    #expect(choice.resolve(appStyle: .flick, appChangeID: UUID()) == .flick)
    #expect(choice.chosenOnKeyboard == nil)
  }

  @Test("本体アプリで A→B→A と変えた間に読まなくても、変更として扱う")
  func appRoundTripIsAChange() {
    var choice = KeyboardInputStyleChoice()
    _ = choice.resolve(appStyle: .flick, appChangeID: UUID())
    choice.choose(.roman)
    // 本体アプリでローマ字→フリックと選んだ（キーボードは間を読んでいない）
    #expect(choice.resolve(appStyle: .flick, appChangeID: UUID()) == .flick)
  }

  @Test("古い保存形式（識別子なし）から識別子のある形式に変わったら、本体アプリで選んだとする")
  func firstChangeIDAfterOldFormatIsAChange() {
    var choice = KeyboardInputStyleChoice(chosenOnKeyboard: .roman, lastSeenAppStyle: .flick)
    // 古い形式で値が変わらない間はキーボード上の選択を使う
    #expect(choice.resolve(appStyle: .flick) == .roman)
    #expect(choice.lastSeenAppChangeID == nil)
    #expect(choice.resolve(appStyle: .flick, appChangeID: UUID()) == .flick)
    #expect(choice.chosenOnKeyboard == nil)
  }

  @Test("初めて読めたときは、識別子があってもそれより前のキーボード上の選択を残す")
  func firstReadWithChangeIDKeepsChoice() {
    let changeID = UUID()
    var choice = KeyboardInputStyleChoice(chosenOnKeyboard: .roman)
    #expect(choice.resolve(appStyle: .flick, appChangeID: changeID) == .roman)
    #expect(choice.lastSeenAppChangeID == changeID)
  }

  @Test("初めて読めたときは、本体アプリでキーボード上の選択より後に選んでいれば本体アプリの設定を使う")
  func firstReadAfterLaterAppChoiceUsesApp() {
    let chosenAt = Date(timeIntervalSince1970: 1_000)
    var choice = KeyboardInputStyleChoice()
    // フルアクセスがない間にキーボード上で選んだ
    choice.choose(.roman, at: chosenAt)
    #expect(choice.resolve(appStyle: nil) == .roman)
    // その後に本体アプリでフリックを選び、フルアクセスを許可した
    #expect(
      choice.resolve(
        appStyle: .flick, appChangeID: UUID(), appChangedAt: chosenAt.addingTimeInterval(60))
        == .flick)
    #expect(choice.chosenOnKeyboard == nil)
    #expect(choice.chosenOnKeyboardAt == nil)
  }

  @Test("初めて読めたときは、本体アプリで選んだのがキーボード上の選択より前ならキーボード上の選択を使う")
  func firstReadAfterEarlierAppChoiceKeepsChoice() {
    let chosenAt = Date(timeIntervalSince1970: 1_000)
    var choice = KeyboardInputStyleChoice()
    choice.choose(.roman, at: chosenAt)
    #expect(
      choice.resolve(
        appStyle: .flick, appChangeID: UUID(), appChangedAt: chosenAt.addingTimeInterval(-60))
        == .roman)
    #expect(choice.chosenOnKeyboard == .roman)
  }

  @Test("読めない間に本体アプリで選び、その後キーボード上で選んでいたら、キーボード上の選択を使う")
  func rereadAfterLaterKeyboardChoiceKeepsChoice() {
    let appChangedAt = Date(timeIntervalSince1970: 1_000)
    var choice = KeyboardInputStyleChoice(lastSeenAppStyle: .flick, lastSeenAppChangeID: UUID())
    choice.choose(.roman, at: appChangedAt.addingTimeInterval(60))
    #expect(
      choice.resolve(appStyle: .flick, appChangeID: UUID(), appChangedAt: appChangedAt) == .roman)
    #expect(choice.chosenOnKeyboard == .roman)
  }

  @Test("キーボード上で選んだ後に本体アプリで選び直したら、本体アプリの設定を使う")
  func rereadAfterLaterAppChoiceUsesApp() {
    let chosenAt = Date(timeIntervalSince1970: 1_000)
    var choice = KeyboardInputStyleChoice(lastSeenAppStyle: .flick, lastSeenAppChangeID: UUID())
    choice.choose(.roman, at: chosenAt)
    #expect(
      choice.resolve(
        appStyle: .flick, appChangeID: UUID(), appChangedAt: chosenAt.addingTimeInterval(60))
        == .flick)
    #expect(choice.chosenOnKeyboard == nil)
  }

  @Test("読めない間は、覚えている識別子を変えない")
  func unreadableKeepsChangeID() {
    let changeID = UUID()
    var choice = KeyboardInputStyleChoice(
      chosenOnKeyboard: .roman, lastSeenAppStyle: .flick, lastSeenAppChangeID: changeID)
    #expect(choice.resolve(appStyle: nil) == .roman)
    #expect(choice.lastSeenAppChangeID == changeID)
    #expect(choice.resolve(appStyle: .flick, appChangeID: changeID) == .roman)
  }
}
