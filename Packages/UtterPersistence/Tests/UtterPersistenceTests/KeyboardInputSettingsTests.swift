import Foundation
import Testing

@testable import UtterPersistence

/// キーボードの設定の共有（iOS-IME-04・07, iAC-15, #283）
struct KeyboardInputSettingsTests {
  private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("KeyboardInputSettingsTests-\(UUID().uuidString)")
  }

  @Test("既定はフリック・ライブ変換オン・学習オフ")
  func defaults() {
    let settings = KeyboardInputSettings.default
    #expect(settings.inputStyle == .flick)
    #expect(settings.liveConversion)
    #expect(!settings.learningEnabled)
    #expect(settings.learningResetID == nil)
    #expect(settings.version == KeyboardInputSettings.currentVersion)
  }

  @Test("保存して読み直すと同じ値になる")
  func roundTrip() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = KeyboardInputSettingsStore(directory: directory, fileProtection: .none)
    #expect(try store.load() == nil)
    let settings = KeyboardInputSettings(
      inputStyle: .roman, liveConversion: false, learningEnabled: true, learningResetID: UUID())
    try store.save(settings)
    #expect(try store.load() == settings)
  }

  @Test("ない値・知らない値は既定で読む（保存形式の版が違っても読める）")
  func decodesMissingAndUnknownValuesAsDefaults() throws {
    let json = #"{"version": 2, "inputStyle": "godan", "learningEnabled": true, "future": 1}"#
    let settings = try JSONDecoder().decode(KeyboardInputSettings.self, from: Data(json.utf8))
    #expect(settings.inputStyle == .flick)
    #expect(settings.liveConversion)
    #expect(settings.learningEnabled)
    #expect(settings.learningResetID == nil)
    let empty = try JSONDecoder().decode(KeyboardInputSettings.self, from: Data("{}".utf8))
    #expect(empty == .default)
  }

  @Test("書くときは今の版を書く")
  func encodesCurrentVersion() throws {
    let data = try JSONEncoder().encode(KeyboardInputSettings.default)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["version"] as? Int == KeyboardInputSettings.currentVersion)
  }

  @Test("壊れたファイルは読めないとして扱う")
  func corruptedFile() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: directory.appendingPathComponent("settings.json"))
    let store = KeyboardInputSettingsStore(directory: directory, fileProtection: .none)
    #expect(throws: SharedResultStoreError.corruptedResult) { try store.load() }
  }

  @Test("フルアクセスがない・読めないときは既定で動き、学習しない。学習を消す指示も実行せずに残す")
  func unreadableUsesDefaultsWithoutLearning() {
    let stored = KeyboardInputSettings(
      inputStyle: .roman, liveConversion: false, learningEnabled: true, learningResetID: UUID())
    let noFullAccess = KeyboardInputSettingsResolution.resolve(
      loaded: .success(stored), hasFullAccess: false, performedLearningResetID: nil)
    let unreadable = KeyboardInputSettingsResolution.resolve(
      loaded: .failure(SharedResultStoreError.fileAccessDenied), hasFullAccess: true,
      performedLearningResetID: nil)
    for resolution in [noFullAccess, unreadable] {
      #expect(resolution.settings == .default)
      #expect(!resolution.usesLearning)
      #expect(resolution.learningResetToPerform == nil)
    }
  }

  @Test("入力方式の変更の識別子を保存して読み直せ、古い保存形式（識別子なし）は nil で読む")
  func inputStyleChangeIDRoundTrip() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = KeyboardInputSettingsStore(directory: directory, fileProtection: .none)
    let changeID = UUID()
    let changedAt = Date(timeIntervalSince1970: 1_000)
    try store.save(
      KeyboardInputSettings(
        inputStyle: .roman, inputStyleChangeID: changeID, inputStyleChangedAt: changedAt))
    #expect(try store.load()?.inputStyleChangeID == changeID)
    #expect(try store.load()?.inputStyleChangedAt == changedAt)
    let old = #"{"version": 1, "inputStyle": "roman", "liveConversion": true}"#
    let decoded = try JSONDecoder().decode(KeyboardInputSettings.self, from: Data(old.utf8))
    #expect(decoded.inputStyle == .roman)
    #expect(decoded.inputStyleChangeID == nil)
    #expect(decoded.inputStyleChangedAt == nil)
  }

  @Test("本体アプリの入力方式は、フルアクセスがあり App Group のファイルを読めたときだけ使う")
  func appInputStyleOnlyWhenReadable() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = KeyboardInputSettingsStore(directory: directory, fileProtection: .none)

    // ファイルがない（一度も保存していない）: 本体アプリの設定は既定（フリック）として読めた
    let neverSaved = KeyboardInputSettingsResolution.resolve(
      store: store, hasFullAccess: true, performedLearningResetID: nil)
    #expect(neverSaved.appInputStyle == .flick)
    #expect(neverSaved.appInputStyleChangeID == nil)

    let changeID = UUID()
    try store.save(KeyboardInputSettings(inputStyle: .roman, inputStyleChangeID: changeID))
    let readable = KeyboardInputSettingsResolution.resolve(
      store: store, hasFullAccess: true, performedLearningResetID: nil)
    #expect(readable.appInputStyle == .roman)
    #expect(readable.appInputStyleChangeID == changeID)

    // フルアクセスがない: ファイルがあっても読めないとする
    let noFullAccess = KeyboardInputSettingsResolution.resolve(
      store: store, hasFullAccess: false, performedLearningResetID: nil)
    #expect(noFullAccess.appInputStyle == nil)
    #expect(noFullAccess.appInputStyleChangeID == nil)
    #expect(noFullAccess.settings == .default)

    // App Group がない（store が nil）: 読めないとする
    let noStore = KeyboardInputSettingsResolution.resolve(
      store: nil, hasFullAccess: true, performedLearningResetID: nil)
    #expect(noStore.appInputStyle == nil)
    #expect(noStore.appInputStyleChangeID == nil)
    #expect(noStore.settings == .default)

    // 読み込みに失敗（壊れている）: 読めないとする
    try Data("not json".utf8).write(to: directory.appendingPathComponent("settings.json"))
    let corrupted = KeyboardInputSettingsResolution.resolve(
      store: store, hasFullAccess: true, performedLearningResetID: nil)
    #expect(corrupted.appInputStyle == nil)
    #expect(corrupted.appInputStyleChangeID == nil)
    #expect(corrupted.settings == .default)
    #expect(!corrupted.usesLearning)
  }

  @Test("一度も保存していなければ既定の設定で、読めないとはしない")
  func neverSavedUsesDefaults() {
    let resolution = KeyboardInputSettingsResolution.resolve(
      loaded: .success(nil), hasFullAccess: true, performedLearningResetID: nil)
    #expect(resolution.settings == .default)
    #expect(!resolution.usesLearning)
  }

  @Test("学習はオンのときだけ使う")
  func learningFollowsSetting() {
    for enabled in [true, false] {
      let resolution = KeyboardInputSettingsResolution.resolve(
        loaded: .success(KeyboardInputSettings(learningEnabled: enabled)), hasFullAccess: true,
        performedLearningResetID: nil)
      #expect(resolution.usesLearning == enabled)
    }
  }

  @Test("「学習を消す」は、まだ実行していないものだけを1回実行する")
  func learningResetRunsOnce() {
    let resetID = UUID()
    let settings = KeyboardInputSettings(learningEnabled: false, learningResetID: resetID)
    let first = KeyboardInputSettingsResolution.resolve(
      loaded: .success(settings), hasFullAccess: true, performedLearningResetID: nil)
    #expect(first.learningResetToPerform == resetID)
    let again = KeyboardInputSettingsResolution.resolve(
      loaded: .success(settings), hasFullAccess: true, performedLearningResetID: resetID)
    #expect(again.learningResetToPerform == nil)
    let newer = KeyboardInputSettingsResolution.resolve(
      loaded: .success(settings), hasFullAccess: true, performedLearningResetID: UUID())
    #expect(newer.learningResetToPerform == resetID)
  }

  @Test("学習を消すと、学習のファイル（一時ファイル・中断の印を含む）だけを消し、ほかのファイルは残す")
  func removesOnlyLearningFiles() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let learning = [
      "memory.loudstxt3", "memory.loudschars2", "memory.memorymetadata", "memory.louds",
      "memory.loudstxt3.2", "memory.louds.2", "memory.pause", "learningMemory.txt",
    ]
    let others = ["user.louds.json", "themes", "settings.plist"]
    for name in learning + others {
      try Data().write(to: directory.appendingPathComponent(name))
    }
    try KeyboardLearningData.removeAll(in: directory)
    let remaining = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    #expect(remaining == Set(others))
  }

  @Test("学習のディレクトリがなければ何もしない")
  func removingFromMissingDirectoryDoesNothing() throws {
    try KeyboardLearningData.removeAll(in: temporaryDirectory())
  }
}
