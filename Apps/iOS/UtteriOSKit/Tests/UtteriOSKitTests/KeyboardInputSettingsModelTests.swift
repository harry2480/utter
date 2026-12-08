import Foundation
import Synchronization
import Testing
import UtterPersistence

@testable import UtteriOSKit

/// 本体アプリの「キーボード」の設定画面（iOS-IME-04・07, iAC-15, #283）
@MainActor
struct KeyboardInputSettingsModelTests {
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeyboardInputSettingsModelTests-\(UUID().uuidString)")

  private var store: KeyboardInputSettingsStore {
    KeyboardInputSettingsStore(directory: directory, fileProtection: .none)
  }

  @Test("保存していなければ既定（フリック・ライブ変換オン・学習オフ）を出す")
  func showsDefaults() {
    let model = KeyboardInputSettingsModel(store: store)
    #expect(model.isAvailable)
    #expect(model.settings == .default)
  }

  @Test("変えた値を App Group のファイルに書き、キーボードが読める")
  func savesChanges() throws {
    let model = KeyboardInputSettingsModel(store: store)
    model.setInputStyle(.roman)
    model.setLiveConversion(false)
    model.setLearningEnabled(true)
    let saved = try #require(try store.load())
    #expect(saved.inputStyle == .roman)
    #expect(!saved.liveConversion)
    #expect(saved.learningEnabled)
    #expect(!model.saveFailed)
    #expect(KeyboardInputSettingsModel(store: store).settings == saved)
  }

  @Test("「学習を消す」は押すたびに新しい識別子を書く。学習のオン・オフは変えない。開き直すと指示の保存の表示を戻す")
  func resetLearningWritesNewID() throws {
    let ids = [UUID(), UUID()]
    let counter = Counter()
    let model = KeyboardInputSettingsModel(store: store, makeResetID: { ids[counter.next()] })
    model.setLearningEnabled(true)
    model.resetLearning()
    #expect(try store.load()?.learningResetID == ids[0])
    #expect(model.learningResetRequested)
    model.resetLearning()
    #expect(try store.load()?.learningResetID == ids[1])
    #expect(try store.load()?.learningEnabled == true)
    model.reload()
    #expect(!model.learningResetRequested)
  }

  @Test("入力方式を選ぶたびに（今の値を選び直したときも）新しい識別子を書く")
  func setInputStyleWritesNewChangeID() throws {
    let ids = [UUID(), UUID(), UUID()]
    let counter = Counter()
    let model = KeyboardInputSettingsModel(
      store: store, makeInputStyleChangeID: { ids[counter.next()] })
    model.setInputStyle(.roman)
    #expect(try store.load()?.inputStyleChangeID == ids[0])
    #expect(try store.load()?.inputStyleChangedAt != nil)
    model.setInputStyle(.roman)
    #expect(try store.load()?.inputStyleChangeID == ids[1])
    #expect(try store.load()?.inputStyle == .roman)
    // ほかの設定を変えても、入力方式の識別子は変えない
    model.setLiveConversion(false)
    #expect(try store.load()?.inputStyleChangeID == ids[1])
  }

  @Test("App Group がないビルドでは変えられない")
  func unavailableWithoutAppGroup() {
    let model = KeyboardInputSettingsModel(store: nil)
    #expect(!model.isAvailable)
    model.setLearningEnabled(true)
    model.resetLearning()
    #expect(model.settings == .default)
    #expect(!model.learningResetRequested)
  }

  @Test("保存できなければ画面の値を変えずに失敗を出す")
  func keepsValueWhenSaveFails() throws {
    // 保存先のディレクトリの代わりにファイルを置いて、書けなくする
    try Data().write(to: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = KeyboardInputSettingsModel(store: store)
    model.setInputStyle(.roman)
    #expect(model.settings.inputStyle == .flick)
    #expect(model.saveFailed)
  }

  @Test("保存済みの設定を読めなければ、既定の値を出して読めなかったことを出す。保存できれば消える")
  func showsLoadFailure() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data("not json".utf8).write(to: directory.appendingPathComponent("settings.json"))
    let model = KeyboardInputSettingsModel(store: store)
    #expect(model.loadFailed)
    #expect(model.settings == .default)
    model.setInputStyle(.roman)
    #expect(!model.loadFailed)
    #expect(try store.load()?.inputStyle == .roman)
  }

  @Test("開き直すと保存済みの値を読み直す")
  func reloadsSavedValue() throws {
    let model = KeyboardInputSettingsModel(store: store)
    try store.save(KeyboardInputSettings(inputStyle: .roman))
    model.reload()
    #expect(model.settings.inputStyle == .roman)
  }
}

/// 呼ばれた回数を数える（`@Sendable` のクロージャーから使う）
private final class Counter: Sendable {
  private let value = Mutex(0)

  func next() -> Int {
    value.withLock { current in
      defer { current += 1 }
      return current
    }
  }
}
