import Foundation
import Testing

/// 画像を翻訳（TRN-14）。画像の中の文字を Mac の中で読み取り、入力欄に入れる。文字認識は Stub に置き換える
@MainActor
struct TranslationImageTextTests {
  private struct StubReader: TranslationImageTextReading {
    var lines: [String] = []
    var fails = false
    struct Failure: Error {}

    func readLines(in data: Data) async throws -> [String] {
      if fails { throw Failure() }
      return lines
    }
  }

  @Test("TRN-14: 読み取った行を、空の行を除いて読む順に改行でつなぐ")
  func joinsLines() async {
    let model = TranslationPanelModel()
    model.imageReader = StubReader(lines: ["  Hello world. ", "", "これはテストです。"])
    let text = await model.readImage(.image(Data([1, 2, 3])))
    #expect(text == "Hello world.\nこれはテストです。")
    #expect(model.imageReadState == .idle)
  }

  @Test("TRN-14: 文字がない・読めない・大きすぎる画像は、理由を出して何も入れない")
  func problems() async {
    let model = TranslationPanelModel()
    model.imageReader = StubReader(lines: [" "])
    #expect(await model.readImage(.image(Data([1]))) == nil)
    #expect(model.imageReadState == .problem(.noText))

    model.imageReader = StubReader(fails: true)
    #expect(await model.readImage(.image(Data([1]))) == nil)
    #expect(model.imageReadState == .problem(.unreadable))

    #expect(await model.readImage(.tooLarge) == nil)
    #expect(model.imageReadState == .problem(.tooLarge))

    // 空の状態に戻すと案内を消す
    model.reset()
    #expect(model.imageReadState == .idle)
  }

  @Test("TRN-14: 読み取った文字は、入力欄の文の後ろに改行をはさんで足す")
  func appendsToDraft() {
    #expect(TranslationImageInput.appending("B", to: "") == "B")
    #expect(TranslationImageInput.appending("B", to: " \n") == "B")
    #expect(TranslationImageInput.appending("B", to: "A\n") == "A\nB")
    // 打ってある文の先頭の字下げは消さない
    #expect(TranslationImageInput.appending("B", to: "    let x = 1") == "    let x = 1\nB")
  }

  @Test("TRN-14: 画像のファイルだけを読み、画像でないファイルは読まない")
  func readsOnlyImageFiles() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let image = directory.appendingPathComponent("a.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: image)
    let text = directory.appendingPathComponent("a.txt")
    try Data("hello".utf8).write(to: text)

    #expect(TranslationImageInput.from(fileURL: image) == .image(Data([0x89, 0x50, 0x4E, 0x47])))
    #expect(TranslationImageInput.from(fileURL: text) == nil)
    // 画像のファイルのはずが読み込めない（消したなど）ときは、画像でないとはせず読めない理由を出す
    let missing = directory.appendingPathComponent("gone.png")
    #expect(TranslationImageInput.from(fileURL: missing) == .unreadable)
    #expect(TranslationImageInput.tiff(Data([0, 1])).loaded() == .image(Data([0, 1])))
  }

  @Test("TRN-14: ファイルの画像は読み込んでから読み取り、読み込めなければ理由を出す")
  func readsFileInput() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let image = directory.appendingPathComponent("a.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: image)
    let model = TranslationPanelModel()
    model.imageReader = StubReader(lines: ["Hello."])
    #expect(await model.readImage(.file(image)) == "Hello.")

    #expect(await model.readImage(.file(directory.appendingPathComponent("gone.png"))) == nil)
    #expect(model.imageReadState == .problem(.unreadable))
  }

  @Test("TRN-14: 受けたあと読み取りが始まる前に閉じても、読み取った文字は入力欄に足さない")
  func resetBeforeReadStarts() async {
    let model = TranslationPanelModel()
    model.imageReader = StubReader(lines: ["Hello."])
    let number = model.beginImageRead()
    #expect(model.imageReadState == .reading)
    model.reset()
    #expect(await model.readImage(.image(Data([1])), number: number) == nil)
    #expect(model.imageReadState == .idle)
  }

  /// 読み取りを止めておき、テストが許したときに行を返す
  private actor GatedReader: TranslationImageTextReading {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var started = false

    func readLines(in data: Data) async -> [String] {
      started = true
      await withCheckedContinuation { waiters.append($0) }
      return ["Hello."]
    }

    func release() {
      for waiter in waiters { waiter.resume() }
      waiters = []
    }
  }

  @Test("TRN-14: 読み取りの途中でウィンドウを閉じたら、後から読み取れた文字は入力欄に足さない")
  func resetDiscardsPendingRead() async throws {
    let model = TranslationPanelModel()
    let reader = GatedReader()
    model.imageReader = reader
    let read = Task { await model.readImage(.image(Data([1]))) }
    for _ in 0..<10_000 where await !reader.started { await Task.yield() }
    try #require(await reader.started)
    #expect(model.imageReadState == .reading)

    model.reset()
    await reader.release()
    #expect(await read.value == nil)
    #expect(model.imageReadState == .idle)
  }

  @Test("TRN-14: 読み取った文字は、入力欄が空で訳す欄のときだけそのまま訳す")
  func translatesRightAwayOnlyWhenEmpty() {
    func check(
      _ previous: String = "", _ text: String = "Hello.", translate: Bool = true,
      conversation: Bool = false, translating: Bool = false
    ) -> Bool {
      TranslationImageInput.translatesRightAway(
        previousDraft: previous, text: text, isTranslateMode: translate,
        isConversation: conversation, isTranslating: translating, maxCharacters: 10)
    }
    #expect(check())
    #expect(check(" \n"))
    #expect(!check("打ちかけ"))
    #expect(!check(translate: false))
    #expect(!check(conversation: true))
    #expect(!check(translating: true))
    #expect(!check("", String(repeating: "a", count: 11)))
  }
}
