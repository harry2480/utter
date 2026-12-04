import Foundation
import Testing

@testable import UtterPersistence

/// カスタムタブ・カスタムキーと着せ替え（iOS-IME-06, iAC-17, #284）
struct KeyboardCustomizationTests {
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeyboardCustomizationTests-\(UUID().uuidString)")

  private func store() -> KeyboardCustomizationStore {
    KeyboardCustomizationStore(directory: directory, fileProtection: .none)
  }

  @Test("タブのキーの数を格子にそろえ、行・列を範囲に収める")
  func normalizesTab() {
    let tab = KeyboardCustomTab(name: "記号", rowCount: 2, columnCount: 2, keys: [.input("a")])
    #expect(tab.keys == [.input("a"), .empty, .empty, .empty])
    let large = KeyboardCustomTab(name: "大", rowCount: 100, columnCount: 0)
    #expect(large.rowCount == KeyboardCustomTab.rowRange.upperBound)
    #expect(large.columnCount == KeyboardCustomTab.columnRange.lowerBound)
    #expect(large.keys.count == large.rowCount * large.columnCount)
  }

  @Test("行・列を変えても、残る位置のキーはそのまま残す")
  func resizeKeepsKeysInPlace() {
    let tab = KeyboardCustomTab(
      name: "t", rowCount: 2, columnCount: 2,
      keys: [.input("a"), .input("b"), .input("c"), .input("d")])
    let wider = tab.resized(rowCount: 2, columnCount: 3)
    #expect(wider.keys == [.input("a"), .input("b"), .empty, .input("c"), .input("d"), .empty])
    let smaller = wider.resized(rowCount: 1, columnCount: 1)
    #expect(smaller.keys == [.input("a")])
  }

  @Test("保存して読み直すと同じ内容になる（フリック・着せ替えの選択を含む）")
  func roundTrip() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(try store().load() == nil)
    let theme = KeyboardTheme(
      name: "夜", backgroundColor: .init(red: 0.1, green: 0.1, blue: 0.2))
    var key = KeyboardCustomKey.input("あ")
    key.flicks = [.top: .init(input: "い"), .left: .init(label: "う!", input: "う")]
    let customization = KeyboardCustomization(
      tabs: [
        KeyboardCustomTab(
          name: "記号", rowCount: 1, columnCount: 3, keys: [key, .init(kind: .delete), .empty])
      ],
      themes: [theme], selectedThemeID: theme.id)
    try store().save(customization)
    let loaded = try #require(try store().load())
    #expect(loaded == customization)
    #expect(loaded.selectedTheme == theme)
  }

  @Test("知らない値・壊れた要素は既定で読み、ほかの要素は残す")
  func decodesUnknownValues() throws {
    let tabID = UUID()
    let json = """
      {"version": 9, "future": 1,
       "tabs": [
         {"id": "\(tabID.uuidString)", "name": "t", "rowCount": 1, "columnCount": 2,
          "keys": [{"kind": "teleport"}, {"kind": "input", "input": "a", "flicks": {"up": {"input": "x"}}}]},
         {"name": "IDがない"}
       ],
       "themes": [{"id": "\(UUID().uuidString)", "name": "x", "backgroundImageFileName": "../secret.jpg"}],
       "selectedThemeID": "not-a-uuid"}
      """
    let value = try JSONDecoder().decode(KeyboardCustomization.self, from: Data(json.utf8))
    #expect(value.tabs.map(\.id) == [tabID])
    #expect(value.tabs[0].keys == [.empty, .input("a")])
    #expect(value.themes.count == 1)
    #expect(value.themes[0].backgroundImageFileName == nil)
    #expect(value.selectedThemeID == nil)
    #expect(value.selectedTheme == nil)
  }

  @Test("色の成分は 0〜1 に収める")
  func clampsColors() {
    let color = KeyboardTheme.Color(red: 2, green: -1, blue: .nan, opacity: 0.5)
    #expect(color == KeyboardTheme.Color(red: 1, green: 0, blue: 0, opacity: 0.5))
  }

  @Test("背景画像は決まった形の名前だけを受け付け、使わなくなった画像は保存のときに消す")
  func managesImages() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = store()
    let used = try store.saveImage(Data([0xFF, 0xD8]))
    let unused = try store.saveImage(Data([0xFF, 0xD8]))
    #expect(store.imageData(fileName: used) == Data([0xFF, 0xD8]))
    #expect(store.imageURL(fileName: "../customization.json") == nil)
    #expect(store.imageData(fileName: "background-x.jpg") == nil)
    try store.save(
      KeyboardCustomization(themes: [KeyboardTheme(name: "t", backgroundImageFileName: used)]))
    #expect(store.imageData(fileName: used) != nil)
    #expect(store.imageData(fileName: unused) == nil)
    #expect(throws: SharedResultStoreError.corruptedResult) {
      try store.saveImage(Data(count: KeyboardCustomizationStore.maximumImageByteCount + 1))
    }
  }

  @Test("壊れたファイルは読めないとして扱う")
  func corruptedFile() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: directory.appendingPathComponent("customization.json"))
    #expect(throws: SharedResultStoreError.corruptedResult) { try store().load() }
  }
}
