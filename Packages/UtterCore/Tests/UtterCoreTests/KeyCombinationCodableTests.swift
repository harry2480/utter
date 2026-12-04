import Foundation
import Testing

@testable import UtterCore

struct KeyCombinationCodableTests {
  private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
  }

  private func roundTrip<T: Codable>(_ value: T) throws -> T {
    try JSONDecoder().decode(T.self, from: try JSONEncoder().encode(value))
  }

  @Test("REC-01, REC-02: 通常のキーと修飾キーの組み合わせを保存・復元できる")
  func keyWithModifiersRoundTrips() throws {
    let combination = KeyCombination(key: .space, modifiers: [.option, .shift])

    #expect(try roundTrip(combination) == combination)
  }

  @Test("REC-02: 修飾キー単独の組み合わせも保存・復元できる（割り当てられるかは利用時に判定する）")
  func modifierOnlyRoundTrips() throws {
    let combination = try #require(KeyCombination(modifierOnly: [.function]))

    let decoded = try roundTrip(combination)

    #expect(decoded == combination)
    #expect(decoded.isModifierOnly)
  }

  @Test("REC-02, #390: 修飾キー単独の左右（右 Option 等）も保存・復元できる", arguments: ModifierSide.allCases)
  func modifierOnlySideRoundTrips(side: ModifierSide) throws {
    let combination = try #require(KeyCombination(modifierOnly: [.option], side: side))

    let decoded = try roundTrip(combination)

    #expect(decoded == combination)
    #expect(decoded.side == side)
  }

  @Test("REC-02, #390: 左右の違う修飾キー単独は別の割当として扱う")
  func sidesAreDistinct() throws {
    let left = try #require(KeyCombination(modifierOnly: [.option], side: .left))
    let right = try #require(KeyCombination(modifierOnly: [.option], side: .right))

    #expect(left != right)
  }

  @Test("REC-02, #390: 左右のない保存値（以前の版）と読めない左右は、左右を決めていない割当として読む")
  func missingOrUnknownSideDecodesAsNil() throws {
    let missing = try decode(KeyCombination.self, #"{"modifiers": 2}"#)
    let unknown = try decode(KeyCombination.self, #"{"modifiers": 2, "side": "middle"}"#)

    #expect(missing == KeyCombination(modifierOnly: [.option]))
    #expect(unknown == KeyCombination(modifierOnly: [.option]))
    #expect(missing.side == nil)
  }

  @Test(
    "REC-02, #390: 左右は \"left\" / \"right\" の文字列で保存する（保存形式を変えない）",
    arguments: [(ModifierSide.left, "left"), (.right, "right")])
  func sideIsStoredAsString(side: ModifierSide, stored: String) throws {
    let json = #"{"modifiers": 2, "side": "\#(stored)"}"#
    let decoded = try decode(KeyCombination.self, json)

    #expect(decoded == KeyCombination(modifierOnly: [.option], side: side))
    #expect(decoded.side == side)
  }

  @Test("REC-02, #390: 左右を決めていない割当は side を書き出さない")
  func unsidedOmitsSideKey() throws {
    let combination = try #require(KeyCombination(modifierOnly: [.option]))

    let json = String(decoding: try JSONEncoder().encode(combination), as: UTF8.self)

    #expect(!json.contains("side"))
  }

  @Test(
    "REC-02, #390: 左右は、左右のある修飾キー1つの単独割当だけが持ち、Fn・修飾キー2つ以上では捨てる",
    arguments: [ShortcutModifiers.function, [.option, .command]])
  func sideDroppedWhenNotSingleSidedModifier(modifiers: ShortcutModifiers) throws {
    let combination = try #require(KeyCombination(modifierOnly: modifiers, side: .right))

    #expect(combination.side == nil)
    #expect(combination == KeyCombination(modifierOnly: modifiers))
  }

  @Test("REC-02, #390: 通常のキーの組み合わせの左右は読まない")
  func sideIgnoredForKeyCombination() throws {
    let combination = try decode(
      KeyCombination.self, #"{"key": "space", "modifiers": 2, "side": "right"}"#)

    #expect(combination == KeyCombination(key: .space, modifiers: [.option]))
    #expect(combination.side == nil)
  }

  @Test("REC-01, REC-02: 録音の操作方式を保存・復元できる", arguments: ShortcutTriggerMode.allCases)
  func triggerModeRoundTrips(mode: ShortcutTriggerMode) throws {
    #expect(try roundTrip(mode) == mode)
  }

  @Test("REC-01, REC-02: 録音の操作方式は case 名の文字列として保存する")
  func triggerModeIsStoredAsString() throws {
    #expect(try decode(ShortcutTriggerMode.self, #""toggle""#) == .toggle)
    #expect(try decode(ShortcutTriggerMode.self, #""pushToTalk""#) == .pushToTalk)
    #expect(
      String(decoding: try JSONEncoder().encode(ShortcutTriggerMode.pushToTalk), as: UTF8.self)
        == #""pushToTalk""#)
  }

  @Test("REC-02: 保存したキー名も前後の空白を除いて小文字にそろえる")
  func storedKeyNameIsNormalized() throws {
    let combination = try decode(KeyCombination.self, #"{"key": " Space ", "modifiers": 1}"#)

    #expect(combination == KeyCombination(key: .space, modifiers: [.command]))
  }

  @Test(
    "REC-02: キーも修飾キーもない・空のキー名・定義にない修飾キー・型違いは読み込みを失敗させる",
    arguments: [
      #"{"modifiers": 0}"#,
      #"{"key": null, "modifiers": 0}"#,
      #"{"key": "  ", "modifiers": 1}"#,
      #"{"key": "a", "modifiers": 32}"#,
      #"{"key": "a", "modifiers": 255}"#,
      #"{"key": "a", "modifiers": 256}"#,
      #"{"key": "a", "modifiers": -1}"#,
      #"{"key": "a"}"#,
      #"{"key": 3, "modifiers": 1}"#,
      #""space""#,
    ])
  func invalidCombinationFailsToDecode(json: String) {
    #expect(throws: DecodingError.self) {
      try decode(KeyCombination.self, json)
    }
  }

  @Test("REC-02: 定義済みの修飾キーはすべて読み込める")
  func allKnownModifiersDecode() throws {
    let all: ShortcutModifiers = [.command, .option, .control, .shift, .function]

    #expect(try roundTrip(all) == all)
    #expect(try decode(ShortcutModifiers.self, "31") == all)
  }
}
