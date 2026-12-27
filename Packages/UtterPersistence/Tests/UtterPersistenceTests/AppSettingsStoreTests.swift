import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// テストごとに専用の suite を使い、終わったら消す
private final class TestDefaults {
  let suiteName: String
  let defaults: UserDefaults

  init(_ name: String) throws {
    suiteName = "utter.tests.AppSettingsStore.\(name)"
    defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
  }

  deinit {
    defaults.removePersistentDomain(forName: suiteName)
  }
}

struct AppSettingsStoreTests {
  @Test("AC-06, #303: 読み込み・保存・消去のたびに同意状態を写しに書き、値をコピーした保存先とも写しを共有する")
  func mirrorsConsentState() throws {
    let suite = try TestDefaults("consentMirror")
    let store = AppSettingsStore(defaults: suite.defaults)
    #expect(store.consentMirror.current == nil)

    _ = store.load()
    #expect(store.consentMirror.current == ConsentState())

    var granted = ConsentState()
    granted.grant(.transmission(.textRefinement(.claude)))
    // 同意の画面に渡したコピーで保存しても、送信側が持つ写しに届く
    let copy = store
    try copy.save(AppSettings(consentState: granted))
    #expect(store.consentMirror.current == granted)

    store.reset()
    #expect(store.consentMirror.current == ConsentState())
  }

  @Test("2.3節, AC-06: 版 1 で保存した設定を読み、保存し直すと版 2 になって値を保つ")
  func version1DataIsMigratedOnSave() throws {
    let suite = try TestDefaults("migration")
    var consentState = ConsentState()
    consentState.grant(.transmission(.textRefinement(.claude)))
    let consent = String(decoding: try JSONEncoder().encode(consentState), as: UTF8.self)
    let version1 =
      #"{"version": 1, "maxRecordingDuration": 90, "refinementModel": "model-a", "#
      + #""historyEnabled": true, "consentState": \#(consent)}"#
    suite.defaults.set(Data(version1.utf8), forKey: AppSettingsStore.key)
    let store = AppSettingsStore(defaults: suite.defaults)

    var loaded = store.load()
    loaded.recordingTrigger = .pushToTalk
    try store.save(loaded)

    let data = try #require(suite.defaults.data(forKey: AppSettingsStore.key))
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["version"] as? Int == 2)
    let reloaded = store.load()
    #expect(reloaded.maxRecordingDuration == 90)
    #expect(reloaded.refinementModel == "model-a")
    #expect(reloaded.historyEnabled)
    #expect(reloaded.consentState.allows(.textRefinement(.claude)))
    #expect(reloaded.recordingTrigger == .pushToTalk)
    #expect(reloaded.inputMode == .instant)
  }

  @Test(
    "2.3節, AC-06: 保存値が壊れていれば既定値で復元し、同意は未同意に倒す",
    arguments: [
      Data("not json".utf8),
      Data(),
      Data(#"{"version": 99, "consentState": {}}"#.utf8),
    ])
  func corruptedDataRevertsToDefaults(data: Data) throws {
    let suite = try TestDefaults("corrupted.\(data.count)")
    suite.defaults.set(data, forKey: AppSettingsStore.key)

    let settings = AppSettingsStore(defaults: suite.defaults).load()

    #expect(settings == AppSettings())
    #expect(!settings.consentState.allows(.textRefinement(.claude)))
  }

  @Test("7章, AC-06: reset で保存値を消し、既定値に戻す")
  func resetRemovesStoredSettings() throws {
    let suite = try TestDefaults("reset")
    let store = AppSettingsStore(defaults: suite.defaults)
    var consentState = ConsentState()
    consentState.grant(.transmission(.speechRecognition))
    try store.save(AppSettings(consentState: consentState, historyEnabled: true))

    store.reset()

    #expect(suite.defaults.object(forKey: AppSettingsStore.key) == nil)
    #expect(store.load() == AppSettings())
  }
}
