import Foundation
import Testing
import UtterPersistence

@testable import UtteriOSKit

/// 本体アプリの「カスタムタブ」と「着せ替え」の画面（iOS-IME-06, iAC-17, #284）
@MainActor
struct KeyboardCustomizationModelTests {
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeyboardCustomizationModelTests-\(UUID().uuidString)")

  private var store: KeyboardCustomizationStore {
    KeyboardCustomizationStore(directory: directory, fileProtection: .none)
  }

  @Test("タブを足し・直し・並べ替え・消しでき、App Group のファイルに書く")
  func editsTabs() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    #expect(model.isAvailable)
    let first = try #require(model.addTab(name: " 記号 "))
    let second = try #require(model.addTab(name: "  "))
    #expect(model.customization.tabs.map(\.displayName) == ["記号", "タブ"])
    var edited = first.resized(rowCount: 1, columnCount: 2)
    edited.keys[0] = .input("★")
    edited.name = "星"
    #expect(model.updateTab(edited))
    model.moveTabs(from: [1], to: 0)
    #expect(model.customization.tabs.map(\.id) == [second.id, first.id])
    let saved = try #require(try store.load())
    #expect(saved == model.customization)
    #expect(saved.tabs[1].keys == [.input("★"), .empty])
    model.removeTabs(at: [0])
    #expect(try store.load()?.tabs.map(\.name) == ["星"])
    #expect(!model.updateTab(second))
  }

  @Test("着せ替えを足して選び、消すと既定の見た目に戻す")
  func editsThemes() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    let theme = try #require(model.addTheme(name: "夜"))
    model.selectTheme(theme.id)
    #expect(try store.load()?.selectedTheme == theme)
    model.selectTheme(UUID())
    #expect(model.customization.selectedThemeID == theme.id)
    var dark = theme
    dark.backgroundColor = .init(red: 0, green: 0, blue: 0)
    #expect(model.updateTheme(dark))
    #expect(try store.load()?.selectedTheme?.backgroundColor == dark.backgroundColor)
    model.removeThemes(at: [0])
    #expect(model.customization.selectedThemeID == nil)
    #expect(try store.load()?.themes.isEmpty == true)
  }

  @Test("背景画像を書いて着せ替えに使い、使わなくなったら消す")
  func backgroundImages() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    var theme = try #require(model.addTheme(name: "写真"))
    let name = try #require(model.saveBackgroundImage(Data([1, 2, 3])))
    theme.backgroundImageFileName = name
    #expect(model.updateTheme(theme))
    #expect(model.backgroundImageData(fileName: name) == Data([1, 2, 3]))
    theme.backgroundImageFileName = nil
    #expect(model.updateTheme(theme))
    #expect(model.backgroundImageData(fileName: name) == nil)
  }

  @Test("タブの名前は入力中の値のまま持ち、表示では前後の空白を除く")
  func keepsTabNameAsTyped() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    var tab = try #require(model.addTab(name: "記号"))
    tab.name = "記号 "
    #expect(model.updateTab(tab))
    #expect(model.customization.tabs[0].name == "記号 ")
    #expect(model.customization.tabs[0].displayName == "記号")
  }

  @Test("並べ替えは SwiftUI の onMove と同じく、移す前の位置の前に置く")
  func movesTabsLikeOnMove() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    let a = try #require(model.addTab(name: "a"))
    let b = try #require(model.addTab(name: "b"))
    let c = try #require(model.addTab(name: "c"))
    model.moveTabs(from: [0], to: 3)
    #expect(model.customization.tabs.map(\.id) == [b.id, c.id, a.id])
    model.moveTabs(from: [0, 2], to: 1)
    #expect(model.customization.tabs.map(\.id) == [b.id, a.id, c.id])
    model.moveTabs(from: [9], to: 0)
    #expect(model.customization.tabs.map(\.id) == [b.id, a.id, c.id])
  }

  @Test("App Group がないビルドでは変えられない")
  func unavailableWithoutAppGroup() {
    let model = KeyboardCustomizationModel(store: nil)
    #expect(!model.isAvailable)
    #expect(model.addTab(name: "t") == nil)
    #expect(model.customization.tabs.isEmpty)
  }

  @Test("保存できなければ画面の値を変えずに失敗を出す")
  func keepsValueWhenSaveFails() throws {
    // 読み込んだ後に保存先のディレクトリを書けなくする
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let model = KeyboardCustomizationModel(store: store)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: directory.path)
      try? FileManager.default.removeItem(at: directory)
    }
    #expect(!model.isLocked)
    #expect(model.addTab(name: "t") == nil)
    #expect(model.customization.tabs.isEmpty)
    #expect(model.saveFailed)
  }

  @Test("保存済みの内容を読む権限がなければ、上書きして消さないよう変えさせない")
  func locksWhenUnreadable() throws {
    // 保存先のディレクトリの代わりにファイルを置いて、読めなくする
    try Data().write(to: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardCustomizationModel(store: store)
    #expect(model.loadFailed)
    #expect(model.isLocked)
    #expect(model.addTab(name: "t") == nil)
    #expect(model.saveBackgroundImage(Data([1])) == nil)
  }

  @Test("保存済みの内容を読めなければ、読めなかったことを出す。保存できれば消える")
  func showsLoadFailure() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: directory.appendingPathComponent("customization.json"))
    let model = KeyboardCustomizationModel(store: store)
    #expect(model.loadFailed)
    model.addTab(name: "t")
    #expect(!model.loadFailed)
    #expect(try store.load()?.tabs.count == 1)
  }
}
