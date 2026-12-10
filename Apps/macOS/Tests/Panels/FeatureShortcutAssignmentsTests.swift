import Testing
import UtterCore
import UtterPersistence

/// 翻訳・気軽に聞くのショートカットの枠（#438）。録音・Edit Mode・互いと同じ組み合わせを登録せず、
/// 機能どうしで割当を入れ替えても utter の中で二重に登録しない
@MainActor
struct FeatureShortcutAssignmentsTests {
  let registrar = StubHotKeyRegistrar()
  let editMode: FeatureShortcut
  let translation: FeatureShortcut
  let ask: FeatureShortcut
  let assignments: ShortcutAssignments
  private var heldByRecording: KeyCombination?

  init() {
    registrar.rejectsDuplicates = true
    editMode = FeatureShortcut(registrar: registrar, systemShortcuts: { [] }, onPress: {})
    translation = FeatureShortcut(
      registrar: registrar, systemShortcuts: { [] }, onPress: {},
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳")
    ask = FeatureShortcut(
      registrar: registrar, systemShortcuts: { [] }, onPress: {},
      bindingID: FeatureShortcut.askBindingID, label: "気軽に聞く")
    assignments = ShortcutAssignments(
      editMode: editMode, translation: translation, ask: ask, updateRecording: { _ in },
      heldByRecording: { nil })
  }

  private static func combination(_ text: String) throws -> KeyCombination {
    try #require(ShortcutNotation.parse(text))
  }

  private func save(
    recording: KeyCombination? = nil, edit: KeyCombination? = nil,
    translation: KeyCombination? = nil, translationEnabled: Bool = true,
    ask: KeyCombination? = nil, askEnabled: Bool = true
  ) {
    assignments.update(
      from: AppSettings(
        recordingShortcut: recording, editModeShortcut: edit,
        translationEnabled: translationEnabled, translationShortcut: translation,
        askEnabled: askEnabled, askShortcut: ask))
  }

  @Test("TRN-01, ASK-01: 既定（オフ・未割り当て）では何も登録せず、メニューにも出さない")
  func defaultsRegisterNothing() {
    assignments.update(from: AppSettings())
    #expect(translation.status == .unassigned)
    #expect(ask.status == .unassigned)
    #expect(translation.statusText == nil)
    #expect(ask.statusText == nil)
    #expect(registrar.registered.isEmpty)
  }

  @Test("TRN-01, ASK-01: 機能をオフにしている間は、割り当てていてもショートカットを登録しない")
  func disabledFeaturesAreNotRegistered() throws {
    let t = try Self.combination("ctrl+shift+t")
    let a = try Self.combination("ctrl+shift+a")
    save(translation: t, translationEnabled: false, ask: a, askEnabled: false)
    #expect(translation.status == .unassigned)
    #expect(ask.status == .unassigned)
    #expect(registrar.registered.isEmpty)

    save(translation: t, ask: a)
    #expect(translation.status == .active(t))
    #expect(ask.status == .active(a))
    #expect(translation.statusText == "翻訳: \(ShortcutNotation.display(t))")

    // オフに戻すと登録を外す
    save(translation: t, translationEnabled: false, ask: a)
    #expect(translation.status == .unassigned)
    #expect(registrar.registered.count == 1)
  }

  @Test("TRN-01, ASK-01: 録音・Edit Mode・先の機能と同じ組み合わせは登録しない")
  func rejectsDuplicates() throws {
    let r = try Self.combination("ctrl+option+r")
    let e = try Self.combination("ctrl+option+e")
    save(recording: r, edit: e, translation: r, ask: e)
    #expect(translation.status == .unavailable(r, .sameAsRecording))
    guard case .unavailable(e, .invalid(let issues)) = ask.status else {
      Issue.record("Edit Mode と同じキーを登録した")
      return
    }
    #expect(
      issues.contains {
        if case .conflict(FeatureShortcut.editModeBindingID, _) = $0 { true } else { false }
      })

    // 翻訳と聞くが同じなら、先の翻訳を使い、聞くは登録しない
    let t = try Self.combination("ctrl+shift+t")
    save(recording: r, edit: e, translation: t, ask: t)
    #expect(translation.status == .active(t))
    guard case .unavailable(t, .invalid) = ask.status else {
      Issue.record("翻訳と同じキーを登録した")
      return
    }
    #expect(registrar.duplicateAttempts == 0)
  }

  @Test("TRN-01, ASK-01: 機能どうしで割当を入れ替えても二重に登録せず、どれも使える")
  func swapsWithoutDoubleRegistration() throws {
    let a = try Self.combination("ctrl+option+a")
    let b = try Self.combination("ctrl+option+b")
    let c = try Self.combination("ctrl+option+c")
    save(edit: a, translation: b, ask: c)
    #expect(
      [editMode.status, translation.status, ask.status] == [.active(a), .active(b), .active(c)])

    save(edit: c, translation: a, ask: b)
    #expect(
      [editMode.status, translation.status, ask.status] == [.active(c), .active(a), .active(b)])
    #expect(registrar.duplicateAttempts == 0)
    #expect(registrar.registered.count == 3)
  }

  @Test("TRN-01, ASK-01: 押すと、その機能の onPress だけを呼ぶ")
  func pressCallsOwnHandler() throws {
    var pressed: [String] = []
    let registrar = StubHotKeyRegistrar()
    let t = FeatureShortcut(
      registrar: registrar, systemShortcuts: { [] }, onPress: { pressed.append("t") },
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳")
    t.apply(try Self.combination("ctrl+shift+t"), recordingShortcut: nil, heldByRecording: nil)
    registrar.send(.pressed)
    registrar.send(.released)
    #expect(pressed == ["t"])
  }
}
