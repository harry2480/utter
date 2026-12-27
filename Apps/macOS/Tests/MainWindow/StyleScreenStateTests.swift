import Foundation
import Testing
import UtterCore
import UtterPersistence

/// 文体の画面の状態と保存（#316）
@MainActor
struct StyleScreenStateTests {
  private let suite: TestDefaults
  private let store: AppSettingsStore

  init() throws {
    suite = try TestDefaults()
    store = AppSettingsStore(defaults: suite.defaults)
  }

  @Test("保存済みのオフの区分を読み、知らない識別子は無視する")
  func readsDisabledGroups() {
    var settings = AppSettings()
    settings.disabledStyleGroups = ["mail", "future-group", "terminal"]
    let state = StyleScreenState(settings: settings)
    #expect(state.isEnabled(.chat))
    #expect(state.isEnabled(.mail) == false)
    #expect(state.isEnabled(.terminal) == false)
    #expect(state.disabledGroups == [.mail, .terminal])
  }

  @Test("書き出すと、知らない識別子を残したまま、オフの区分だけを入れ替える")
  func applyingKeepsUnknownIdentifiers() {
    var settings = AppSettings()
    settings.disabledStyleGroups = ["mail", "future-group"]
    var state = StyleScreenState(settings: settings)
    state.setEnabled(true, for: .mail)
    state.setEnabled(false, for: .code)
    let applied = state.applying(to: settings)
    #expect(Set(applied.disabledStyleGroups) == ["code", "future-group"])
  }

  @Test("オフにした区分は保存され、判定器がその区分のアプリを標準にする")
  func toggleSavesAndResolverFollows() {
    let model = StyleScreenModel(store: store)
    model.setEnabled(false, for: .chat)
    #expect(model.state.isEnabled(.chat) == false)
    #expect(model.saveFailed == false)
    let saved = store.load()
    #expect(saved.disabledStyleGroups == ["chat"])
    let resolver = saved.contextStyleResolver.app
    #expect(resolver.style(forBundleID: "com.tinyspeck.slackmacgap") == .standard)
    #expect(resolver.style(forBundleID: "com.apple.mail") == .polite)

    model.setEnabled(true, for: .chat)
    #expect(store.load().disabledStyleGroups.isEmpty)
    #expect(
      store.load().contextStyleResolver.app.style(forBundleID: "com.tinyspeck.slackmacgap")
        == .concise)
  }

  @Test("画面を開いた後にほかで変わった値を、古い値で上書きしない")
  func savingRebasesOnLatestSettings() throws {
    let model = StyleScreenModel(store: store)
    var other = store.load()
    other.disabledStyleGroups = ["mail"]
    other.petEnabled = true
    try store.save(other)

    model.setEnabled(false, for: .code)
    let saved = store.load()
    #expect(Set(saved.disabledStyleGroups) == ["mail", "code"])
    #expect(saved.petEnabled)
    #expect(model.state.disabledGroups == [.mail, .code])
  }

  @Test("同じ値に変えても保存せず、画面は保存済みの値にそろえる")
  func unchangedValueDoesNotSave() throws {
    let model = StyleScreenModel(store: store)
    var other = store.load()
    other.disabledStyleGroups = ["document"]
    try store.save(other)

    model.setEnabled(true, for: .chat)
    #expect(model.state.disabledGroups == [.document])
    #expect(store.load().disabledStyleGroups == ["document"])
  }

  @Test("開き直すと保存済みの値を読み直す")
  func reloadReadsSavedValues() throws {
    let model = StyleScreenModel(store: store)
    var other = store.load()
    other.disabledStyleGroups = ["terminal"]
    try store.save(other)
    #expect(model.state.isEnabled(.terminal))

    model.reload()
    #expect(model.state.isEnabled(.terminal) == false)
    #expect(model.saveFailed == false)
  }
}
