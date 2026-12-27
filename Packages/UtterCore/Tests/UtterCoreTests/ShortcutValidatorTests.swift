import Testing

@testable import UtterCore

struct ShortcutValidatorTests {
  let space = KeyCombination(key: .space, modifiers: [.option])
  let fnOnly = KeyCombination(modifierOnly: [.function])
  let supported = ShortcutValidator(
    capabilities: ShortcutCapabilities(supportsModifierOnly: true, supportsEscapeCapture: false))
  let unsupported = ShortcutValidator(
    capabilities: .keyCombinationsOnly)

  @Test("REC-02: 修飾キー単独の組み合わせは修飾キーが空では作れない")
  func modifierOnlyRequiresModifiers() throws {
    #expect(KeyCombination(modifierOnly: []) == nil)
    let combination = try #require(fnOnly)
    #expect(combination.isModifierOnly)
    #expect(!space.isModifierOnly)
  }

  @Test("REC-02: 自分自身の既存の割当とは比較しない")
  func ignoresOwnBinding() {
    let registered = [ShortcutBinding(id: "utter.record", combination: space)]

    #expect(
      unsupported.issues(for: space, bindingID: "utter.record", registered: registered).isEmpty)
  }

  @Test("REC-02: 修飾キー単独と、その修飾キーを含む組み合わせを重複として検出する")
  func detectsModifierOverlap() throws {
    let fn = try #require(fnOnly)
    let fnA = KeyCombination(key: try #require(ShortcutKey(rawValue: "a")), modifiers: [.function])
    let fnShift = try #require(KeyCombination(modifierOnly: [.function, .shift]))
    let optionSpace = space

    #expect(ShortcutValidator.conflictKind(fn, fnA) == .modifierOverlap)
    #expect(ShortcutValidator.conflictKind(fnA, fn) == .modifierOverlap)
    #expect(ShortcutValidator.conflictKind(fn, fnShift) == .modifierOverlap)
    #expect(ShortcutValidator.conflictKind(fn, optionSpace) == nil)
    #expect(ShortcutValidator.conflictKind(space, fnA) == nil)
  }

  @Test("REC-02: 修飾キー単独は対応可否の設定に従う")
  func modifierOnlyFollowsCapabilities() throws {
    let fn = try #require(fnOnly)

    #expect(
      unsupported.issues(for: fn, bindingID: "utter.record", registered: []) == [
        .modifierOnlyUnsupported
      ])
    #expect(supported.issues(for: fn, bindingID: "utter.record", registered: []).isEmpty)
  }

  @Test("REC-01: 修飾キーなしの Esc はキャンセルに予約されている")
  func escapeIsReserved() {
    #expect(
      supported.issues(for: .escape, bindingID: "utter.record", registered: []) == [
        .reservedForCancel
      ])
    let shiftEscape = KeyCombination(key: .escape, modifiers: [.shift])
    #expect(supported.issues(for: shiftEscape, bindingID: "utter.record", registered: []).isEmpty)
  }

  @Test("REC-02: 複数の問題をまとめて返す")
  func reportsAllIssues() throws {
    let fn = try #require(fnOnly)
    let registered = [
      ShortcutBinding(id: "a", combination: fn),
      ShortcutBinding(
        id: "b", combination: KeyCombination(key: .space, modifiers: [.function, .command])),
      ShortcutBinding(id: "c", combination: space),
    ]

    let issues = unsupported.issues(for: fn, bindingID: "utter.record", registered: registered)

    #expect(
      issues == [
        .modifierOnlyUnsupported,
        .conflict(bindingID: "a", kind: .identical),
        .conflict(bindingID: "b", kind: .modifierOverlap),
      ])
  }
}
