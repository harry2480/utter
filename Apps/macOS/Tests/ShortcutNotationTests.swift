import Testing
import UtterCore

struct ShortcutNotationTests {
  @Test("REC-02: メニューの表記は macOS と同じ修飾キーの順にする")
  func displays() throws {
    let k = try #require(ShortcutKey(rawValue: "k"))
    #expect(
      ShortcutNotation.display(
        KeyCombination(key: k, modifiers: [.command, .shift, .option, .control])) == "⌃⌥⇧⌘K")
    #expect(ShortcutNotation.display(KeyCombination(key: .space, modifiers: .option)) == "⌥Space")
    #expect(
      ShortcutNotation.display(KeyCombination(key: try #require(ShortcutKey(rawValue: "f5"))))
        == "F5")
  }

  @Test("REC-02, #390: 左右を決めた修飾キー単独の組み合わせは、左右を含めて表す")
  func displaysModifierOnlySide() throws {
    let optionWithoutSide = try #require(KeyCombination(modifierOnly: .option))

    #expect(ShortcutNotation.display(ModifierOnlyKey.rightOption.combination) == "右⌥")
    #expect(ShortcutNotation.display(ModifierOnlyKey.leftCommand.combination) == "左⌘")
    #expect(ShortcutNotation.display(optionWithoutSide) == "⌥")
  }
}
