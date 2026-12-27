import Foundation
import Testing
import UtterCore

@testable import UtterPersistence

/// テストごとに専用の suite を使い、終わったら消す
private final class TestDefaults {
  let suiteName: String
  let defaults: UserDefaults

  init(_ name: String) throws {
    suiteName = "utter.tests.ConsentSettingsController.\(name)"
    defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
  }

  deinit {
    defaults.removePersistentDomain(forName: suiteName)
  }
}

struct ConsentSettingsControllerTests {
  @Test("AC-06: 未保存なら画面はすべて未同意")
  func loadsNotGrantedByDefault() throws {
    let suite = try TestDefaults("empty")
    let controller = ConsentSettingsController(store: AppSettingsStore(defaults: suite.defaults))

    let screen = controller.load()

    #expect(screen.consent == ConsentState())
    #expect(screen.rows.allSatisfy { $0.status == .notGranted })
  }

  @Test("AC-06, AC-14: 画面ごとの対象（選択テキストの送信）を、整形とは別に同意・撤回して保存する")
  func savesEditSelectionConsentSeparately() throws {
    let suite = try TestDefaults("editSelection")
    let store = AppSettingsStore(defaults: suite.defaults)
    let controller = ConsentSettingsController(
      store: store, additionalScopes: ConsentScreenState.editModeScopes)
    #expect(
      controller.load().rows.map(\.scope) == [
        .transmission(.textRefinement(.claude)), .transmission(.editSelection(.claude)),
      ])

    let screen = try controller.setGranted(true, for: .transmission(.editSelection(.claude)))

    #expect(screen.shownScopes.contains(.transmission(.editSelection(.claude))))
    #expect(store.load().consentState.allows(.editSelection(.claude)))
    #expect(!store.load().consentState.allows(.textRefinement(.claude)))

    try controller.setGranted(false, for: .transmission(.editSelection(.claude)))
    #expect(!controller.currentConsent().allows(.editSelection(.claude)))
  }

  @Test("AC-06: 撤回は保存した時点で、保存済みの同意状態から送信不可になる")
  func revokeIsPersistedImmediately() throws {
    let suite = try TestDefaults("revoke")
    let store = AppSettingsStore(defaults: suite.defaults)
    let controller = ConsentSettingsController(store: store)
    try controller.setGranted(true, for: .transmission(.textRefinement(.claude)))
    #expect(controller.currentConsent().allows(.textRefinement(.claude)))

    let screen = try controller.setGranted(false, for: .transmission(.textRefinement(.claude)))

    #expect(!controller.currentConsent().allows(.textRefinement(.claude)))
    #expect(!store.load().consentState.allows(.textRefinement(.claude)))
    #expect(
      screen.rows.first { $0.scope == .transmission(.textRefinement(.claude)) }?.status
        == .revoked)
  }

  @Test("2.3節: 同意の操作はほかの設定項目を保存済みの値のまま残す")
  func keepsOtherSettings() throws {
    let suite = try TestDefaults("otherSettings")
    let store = AppSettingsStore(defaults: suite.defaults)
    let controller = ConsentSettingsController(store: store)
    // 画面を開いた後に、ほかの画面で設定が変わった場合
    _ = controller.load()
    let other = AppSettings(
      maxRecordingDuration: 90, refinementEngine: .cloudAI, historyEnabled: true,
      excludedApps: ["com.example.secret"])
    try store.save(other)

    try controller.setGranted(true, for: .crossProviderFallback)

    var expected = other
    expected.consentState.grant(.crossProviderFallback)
    #expect(store.load() == expected)
  }
}
