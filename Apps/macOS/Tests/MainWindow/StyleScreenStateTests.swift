import Foundation
import Testing
import UtterCore
import UtterPersistence

/// スタイル画面の状態と保存（#316）
@MainActor
struct StyleScreenStateTests {
  private let suite: TestDefaults
  private let store: AppSettingsStore

  init() throws {
    suite = try TestDefaults()
    store = AppSettingsStore(defaults: suite.defaults)
  }

  @Test("既定では5つの区分がすべてオン")
  func defaults() {
    let state = StyleScreenState(settings: AppSettings())
    #expect(AppStyleGroup.allCases.allSatisfy { state.isEnabled($0) })
  }

  @Test("区分はチャット・メール・コード・ターミナル・文書の順に並ぶ")
  func groupNames() {
    #expect(
      AppStyleGroup.allCases.map(\.displayName) == ["チャット", "メール", "コード", "ターミナル", "文書"])
  }

  @Test("区分の文体は既定の対応表と同じ（チャットは簡潔、メールは丁寧など）")
  func groupStylesFollowBuiltInTable() {
    #expect(
      AppStyleGroup.allCases.map(\.style) == [.concise, .polite, .technical, .command, .document])
    for entry in AppStyleResolver.builtInGroups {
      #expect(entry.group.style == entry.style)
    }
  }

  @Test("区分ごとにアプリの例・文体の名前と説明・書き方の例がある")
  func groupTexts() {
    for group in AppStyleGroup.allCases {
      #expect(!group.appExamples.isEmpty)
      #expect(!group.style.styleName.isEmpty)
      #expect(!group.style.styleSummary.isEmpty)
      #expect(!group.example.spoken.isEmpty)
      #expect(!group.example.written.isEmpty)
    }
    #expect(
      AppStyleGroup.allCases.map(\.style.styleName) == [
        "簡潔", "丁寧", "技術語を保持", "コマンドを保護", "段落を整形",
      ])
  }

  @Test("ターミナルの例は、コマンドを一字も変えない")
  func terminalExampleKeepsCommand() {
    let example = AppStyleGroup.terminal.example
    #expect(example.spoken == example.written)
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

  @Test("書き出しはほかの項目を変えない")
  func applyingKeepsOtherSettings() {
    var settings = AppSettings()
    settings.petEnabled = true
    settings.siteIdentificationAllowed = true
    var state = StyleScreenState(settings: settings)
    state.setEnabled(false, for: .chat)
    var expected = settings
    expected.disabledStyleGroups = ["chat"]
    #expect(state.applying(to: settings) == expected)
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
