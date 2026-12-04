import Foundation
import Testing

@testable import UtterPersistence

/// キーボードに渡す辞書（iOS-IME-05, iAC-16, #285）
struct KeyboardUserDictionaryTests {
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeyboardUserDictionaryTests-\(UUID().uuidString)")

  @Test("読みのある語の読みと表記だけを書き出す")
  func exportsOnlyTermsWithReadings() {
    let entries = KeyboardUserDictionaryEntry.entries(from: [
      StoredDictionaryTerm(spelling: "Claude Code", reading: "くろーどこーど"),
      StoredDictionaryTerm(spelling: "utter"),
      StoredDictionaryTerm(spelling: "空", reading: ""),
    ])
    #expect(entries == [KeyboardUserDictionaryEntry(reading: "くろーどこーど", spelling: "Claude Code")])
  }

  @Test("書いて読み直すと同じ語になる。ファイルがなければ空")
  func roundTrip() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = KeyboardUserDictionaryStore(directory: directory, fileProtection: .none)
    #expect(try store.load().isEmpty)
    let entries = [
      KeyboardUserDictionaryEntry(reading: "くろーどこーど", spelling: "Claude Code"),
      KeyboardUserDictionaryEntry(reading: "あったー", spelling: "utter"),
    ]
    try store.save(entries)
    #expect(try store.load() == entries)
    try store.save([])
    #expect(try store.load().isEmpty)
  }

  @Test("壊れたファイルは読めないとして扱う")
  func corruptedFile() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: directory.appendingPathComponent("userDictionary.json"))
    let store = KeyboardUserDictionaryStore(directory: directory, fileProtection: .none)
    #expect(throws: SharedResultStoreError.corruptedResult) { try store.load() }
  }
}
