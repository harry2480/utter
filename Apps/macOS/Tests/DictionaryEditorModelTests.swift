import Foundation
import Testing
import UtterPersistence
import UtterText

/// テストごとに一時ディレクトリを作り、終わったら消す。
final class TemporaryDirectory {
  let url: URL

  init() {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("utter-mac-tests-\(UUID().uuidString)", isDirectory: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }
}

@MainActor
struct DictionaryEditorModelTests {
  private let directory = TemporaryDirectory()

  private var databaseURL: URL { directory.url.appendingPathComponent("utter.sqlite") }

  private func makeModel() -> DictionaryEditorModel {
    let url = databaseURL
    return DictionaryEditorModel { DictionaryStore(database: try UtterDatabase.open(at: url)) }
  }

  private func store() throws -> DictionaryStore {
    DictionaryStore(database: try UtterDatabase.open(at: databaseURL))
  }

  @Test("AC-07: 編集した辞書を保存し、開き直しても同じ内容を読み込む")
  func savedEditsSurviveReload() async throws {
    let model = makeModel()
    await model.load()

    #expect(await model.addTerm("utter"))
    #expect(await model.addTerm("Claude"))
    #expect(await model.updateTerm(at: 1, to: "Claude Code"))
    #expect(await model.addRule(pattern: "ぎっとはぶ", replacement: "GitHub", ignoresCase: false))
    #expect(await model.addRule(pattern: "けす", replacement: "", ignoresCase: false))
    #expect(
      await model.updateRule(at: 0, pattern: "ぎっとはぶ", replacement: "GitHub", ignoresCase: true))
    #expect(await model.removeRule(at: 1))
    #expect(await model.removeTerm(at: 0))

    #expect(try store().terms() == ["Claude Code"])
    #expect(
      try store().rules() == [
        StoredReplacementRule(pattern: "ぎっとはぶ", replacement: "GitHub", ignoresCase: true)
      ])

    let reopened = makeModel()
    await reopened.load()
    #expect(reopened.editor == model.editor)
    #expect(reopened.editor?.dictionary.applyingReplacements(to: "ギットハブ") == "ギットハブ")
    #expect(reopened.editor?.dictionary.applyingReplacements(to: "ぎっとはぶ") == "GitHub")
  }

  @Test("TXT-03: 検証に失敗した編集は保存せず、入力値を含まない理由を示す")
  func invalidEditIsNotSaved() async throws {
    let model = makeModel()
    await model.load()
    #expect(await model.addTerm("ひみつのごい"))

    #expect(!(await model.addTerm("ひみつのごい")))
    #expect(model.errorMessage == "同じ辞書語が 1 番目にあります。")
    #expect(!(await model.addRule(pattern: " ", replacement: "x", ignoresCase: false)))
    #expect(model.errorMessage == "置換前の読みを入力してください。")

    #expect(try store().terms() == ["ひみつのごい"])
    #expect(try store().rules().isEmpty)

    #expect(await model.addTerm("utter"))
    #expect(model.errorMessage == nil)
  }

  @Test("失敗の表示は消せて、辞書の内容は変わらない（#314）")
  func clearErrorKeepsDictionary() async throws {
    let model = makeModel()
    await model.load()
    #expect(await model.addTerm("utter"))
    #expect(!(await model.addTerm("utter")))
    #expect(model.errorMessage != nil)
    let before = model.editor

    model.clearError()
    #expect(model.errorMessage == nil)
    #expect(model.editor == before)
    #expect(try store().terms() == ["utter"])
  }

  @Test("TXT-03: 保存された内容から辞書を組み立てられなければ、編集できない状態にする")
  func conflictingStoredRulesFailToLoad() async throws {
    // 大文字小文字を無視するルールと、同じ読みの区別するルールは同時に持てない
    try store().replaceAll(
      terms: [],
      rules: [
        StoredReplacementRule(pattern: "github", replacement: "GitHub", ignoresCase: true),
        StoredReplacementRule(pattern: "GitHub", replacement: "GitHub"),
      ])
    let model = makeModel()

    await model.load()

    #expect(model.state == .failed(.inconsistent))
    #expect(model.editor == nil)
    #expect(!(await model.addTerm("utter")))
    #expect(try store().terms().isEmpty)
  }

  @Test("TXT-03: 保存先を開けなければ、編集できない状態にする")
  func failsWhenStoreCannotOpen() async {
    struct OpenFailure: Error {}
    let model = DictionaryEditorModel { throw OpenFailure() }

    await model.load()

    #expect(model.state == .failed(.unreadable))
  }

  @Test("TXT-03: 保存に失敗した編集は画面に反映せず、理由を示す")
  func failedSaveDoesNotAdvanceState() async throws {
    try store().replaceAll(terms: ["utter"], rules: [])
    // 読み取り専用のファイルは読み取り専用で開かれ、読み込めるが書き込めない
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o444], ofItemAtPath: databaseURL.path)
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o644], ofItemAtPath: databaseURL.path)
    }
    let model = makeModel()
    await model.load()
    let before = model.state
    #expect(model.editor?.terms.map(\.spelling) == ["utter"])

    #expect(!(await model.addTerm("Claude")))

    #expect(model.state == before)
    #expect(model.errorMessage == "辞書を保存できませんでした。")
    #expect(!model.isBusy)
  }

  @Test("TXT-03: 保存中の編集と読み込みは受け付けず、保存した内容を巻き戻さない")
  func rejectsOperationsWhileBusy() async throws {
    let model = makeModel()
    await model.load()

    async let first = model.addTerm("utter")
    async let second = model.addTerm("Claude")
    async let reload: Void = model.load()
    let results = await [first, second]
    await reload

    // どれが先に動くかは決まらないが、成功するのは高々1つで、画面と保存内容は一致する
    #expect(results.filter { $0 }.count <= 1)
    #expect(try store().terms().count == results.filter { $0 }.count)
    #expect(model.editor?.terms.map(\.spelling) == (try store().terms()))
  }

  @Test("TXT-03: テキスト置換の書き出したファイルを取り込み、読みつきの辞書語として保存して件数を示す")
  func importsTextReplacements() async throws {
    try store().addTerm("畔崎", reading: "あぜさき")
    let model = makeModel()
    await model.load()
    let data = try PropertyListSerialization.data(
      fromPropertyList: [
        ["phrase": "畔崎", "shortcut": "くろさき"],
        ["phrase": "大己貴", "shortcut": "おおなむち"],
        ["phrase": "On my way!", "shortcut": "omw"],
      ], format: .xml, options: 0)

    #expect(await model.importTextReplacements(from: data))

    #expect(
      try store().termEntries() == [
        StoredDictionaryTerm(spelling: "畔崎", reading: "くろさき"),
        StoredDictionaryTerm(spelling: "大己貴", reading: "おおなむち"),
      ])
    #expect(model.editor?.terms.map(\.spelling) == ["畔崎", "大己貴"])
    #expect(model.importMessage == "1 語を追加し、1 語の読みを更新しました。読みがひらがなでない 1 件は取り込んでいません。")
    #expect(model.errorMessage == nil)
    model.clearImportMessage()
    #expect(model.importMessage == nil)
  }

  @Test("TXT-03: 読めないファイルは何も保存せず、エラーを出す")
  func rejectsUnreadableTextReplacements() async throws {
    let model = makeModel()
    await model.load()

    #expect(!(await model.importTextReplacements(from: Data())))

    #expect(try store().terms().isEmpty)
    #expect(model.errorMessage != nil)
    #expect(model.importMessage == nil)
  }

  @Test("TXT-03: 読みのある辞書語の表記を画面で直しても、読みを引き継いで保存する")
  func editingTermKeepsReading() async throws {
    try store().addTerm("畔崎", reading: "くろさき")
    let model = makeModel()
    await model.load()

    #expect(await model.updateTerm(at: 0, to: "畦崎"))

    #expect(model.editor?.terms.first?.reading == "くろさき")
    #expect(try store().termEntries() == [StoredDictionaryTerm(spelling: "畦崎", reading: "くろさき")])
  }

  @Test("TXT-03: ひらがなでない読みが保存されていても、その語を読みなしとして辞書を読み込む")
  func invalidStoredReadingIsIgnored() async throws {
    try store().addTerm("utter", reading: "UTTER")
    try store().addTerm("畔崎", reading: "くろさき")
    let model = makeModel()

    await model.load()

    #expect(model.editor?.terms.map(\.reading) == [nil, "くろさき"])
  }

  @Test("TXT-03: 大きすぎるファイルは読まずに、読めないとして扱う")
  func rejectsOversizedFile() async throws {
    let model = makeModel()
    await model.load()
    try FileManager.default.createDirectory(at: directory.url, withIntermediateDirectories: true)
    let url = directory.url.appendingPathComponent("large.plist")
    try Data(count: DictionaryEditorModel.maximumImportFileSize + 1).write(to: url)

    #expect(!(await model.importTextReplacements(contentsOf: url)))
    #expect(model.errorMessage != nil)
  }
}
