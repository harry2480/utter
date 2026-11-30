import Foundation
import Testing
import UtterCore
import UtterPersistence

/// ペット画面の状態と保存（#319）
@MainActor
struct PetScreenStateTests {
  private let suite: TestDefaults
  private let store: AppSettingsStore

  init() throws {
    suite = try TestDefaults()
    store = AppSettingsStore(defaults: suite.defaults)
  }

  @Test("既定ではペットを表示せず、ねこ・中を選び、待機中のようすを出す")
  func defaults() {
    let state = PetScreenState(settings: AppSettings())
    #expect(state.isEnabled == false)
    #expect(state.kind == .cat)
    #expect(state.size == .medium)
    #expect(state.previewMood == .idle)
  }

  @Test("プレビューは待機中と、録音中・認識中・整形中・入力完了・エラーを切り替えられる")
  func previewMoods() {
    #expect(
      PetScreenState.previewMoods == [.idle, .recording, .recognizing, .refining, .done, .failed])
    #expect(Set(PetScreenState.previewMoods) == Set(PetMood.allCases))
    #expect(
      PetScreenState.previewMoods.map(\.previewTitle) == [
        "待機中", "録音中", "認識中", "整形中", "入力完了", "エラー",
      ])
  }

  @Test("大きさの名前は小・中・大")
  func sizeNames() {
    #expect(PetSize.allCases.map(\.displayName) == ["小", "中", "大"])
  }

  @Test("設定に書くのはこの画面の項目だけで、場所・録音中だけ表示などはそのまま")
  func applyingKeepsOtherSettings() {
    var settings = AppSettings()
    settings.petPlacement = .screenCorner
    settings.petOnlyWhileActive = true
    var state = PetScreenState(settings: settings, previewMood: .failed)
    state.isEnabled = true
    state.kind = .slime
    state.size = .large

    let applied = state.applying(to: settings)
    #expect(applied.petEnabled)
    #expect(applied.petID == "slime")
    #expect(applied.petSize == .large)
    #expect(applied.petPlacement == .screenCorner)
    #expect(applied.petOnlyWhileActive)
  }

  @Test("知らないペットの識別子は、ねこを選んでいることにする")
  func unknownPetID() {
    var settings = AppSettings()
    settings.petID = "custom-dragon"
    #expect(PetScreenState(settings: settings).kind == .cat)
  }

  @Test("知らないペットの識別子は、表示や大きさを変えても残し、ペットを選んだときだけ書き換える")
  func unknownPetIDIsKeptUntilSelected() throws {
    var settings = AppSettings()
    settings.petID = "custom-dragon"
    try store.save(settings)
    let model = PetScreenModel(store: store)

    model.setEnabled(true)
    model.setSize(.large)
    #expect(store.load().petID == "custom-dragon")

    // 表示上はねこを選んでいるが、ねこを選び直したら識別子を書き換える
    model.select(.cat)
    #expect(store.load().petID == "cat")
  }

  @Test("変えたらその場で保存し、保存できたことを知らせる")
  func savesImmediately() throws {
    var savedCount = 0
    let model = PetScreenModel(store: store, onSaved: { savedCount += 1 })

    model.setEnabled(true)
    model.select(.chick)
    model.setSize(.small)

    let saved = store.load()
    #expect(saved.petEnabled)
    #expect(saved.petID == "chick")
    #expect(saved.petSize == .small)
    #expect(model.state.kind == .chick)
    #expect(savedCount == 3)
    #expect(model.saveFailed == false)
  }

  @Test("同じ値を選び直しても保存せず、知らせない")
  func unchangedValueDoesNotSave() {
    var savedCount = 0
    let model = PetScreenModel(store: store, onSaved: { savedCount += 1 })
    model.select(.cat)
    model.setSize(.medium)
    model.setEnabled(false)
    #expect(savedCount == 0)
  }

  @Test("プレビューの状態は保存しない")
  func previewIsNotSaved() {
    var savedCount = 0
    let model = PetScreenModel(store: store, onSaved: { savedCount += 1 })
    model.preview(.recording)
    #expect(model.state.previewMood == .recording)
    #expect(savedCount == 0)
    #expect(suite.defaults.data(forKey: AppSettingsStore.key) == nil)
  }

  @Test("保存するときは最新の設定に書き、ほかの画面で変えた値を上書きしない")
  func savesOnTopOfLatestSettings() throws {
    let model = PetScreenModel(store: store)
    // 画面を開いた後に、ほかの画面で同意と場所を変えた
    var other = store.load()
    other.petPlacement = .screenCorner
    other.petOnlyWhileActive = true
    other.consentState.grant(.transmission(.speechRecognition))
    try store.save(other)

    model.setEnabled(true)

    let saved = store.load()
    #expect(saved.petEnabled)
    #expect(saved.petPlacement == .screenCorner)
    #expect(saved.petOnlyWhileActive)
    #expect(saved.consentState.isGranted(.transmission(.speechRecognition)))
  }

  // 保存に失敗したとき（`saveFailed`・画面の値を進めない・知らせない）は、`AppSettingsStore` が
  // UserDefaults への書き込みの失敗を差し込めないため、ここでは確かめない（JSON への変換は失敗しない値だけを持つ）

  @Test("読み直すと保存済みの値になり、プレビューの状態はそのまま、保存の失敗の表示は消える")
  func reloadKeepsPreview() throws {
    let model = PetScreenModel(store: store)
    model.preview(.done)
    var other = store.load()
    other.petID = "dog"
    other.petSize = .large
    try store.save(other)

    model.reload()

    #expect(model.state.kind == .dog)
    #expect(model.state.size == .large)
    #expect(model.state.previewMood == .done)
    #expect(model.saveFailed == false)
  }
}
