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
  }
}
