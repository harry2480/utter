import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import UtterCore

/// 自作のペットの画像の取り込み・読み込み・削除（PET-02, #322）。保存先は一時ディレクトリ
struct CustomPetImageStoreTests {
  /// 縮小の代わりに、受け取った画像の先頭に印を付けて返す。何度呼ばれたかも数える
  private final class StubProcessor: CustomPetImageProcessing {
    private let callCount = Mutex(0)
    private let failsWith: CocoaError?

    init(failsWith: CocoaError? = nil) {
      self.failsWith = failsWith
    }

    var calls: Int { callCount.withLock { $0 } }

    func normalizedPNG(from data: Data, maximumPixelEdge: Int) throws -> Data {
      callCount.withLock { $0 += 1 }
      if let failsWith { throw failsWith }
      return Data("normalized:\(maximumPixelEdge):".utf8) + data
    }
  }

  private static let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
  private static let jpegHeader = Data([0xFF, 0xD8, 0xFF, 0xE0])

  private let root: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "CustomPetImageStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  private func makeStore(_ processor: any CustomPetImageProcessing) -> CustomPetImageStore {
    CustomPetImageStore(
      directory: root.appending(path: "Pets", directoryHint: .isDirectory), processor: processor)
  }

  private func file(_ name: String, _ data: Data) throws -> URL {
    let url = root.appending(path: name, directoryHint: .notDirectory)
    try data.write(to: url)
    return url
  }

  private func savedPetFolders() -> [String] {
    let pets = root.appending(path: "Pets", directoryHint: .isDirectory)
    return (try? FileManager.default.contentsOfDirectory(atPath: pets.path(percentEncoded: false)))
      ?? []
  }

  // MARK: - 識別子

  @Test("識別子は custom- と UUID で、組み込みのペットやパスを指す値は受け付けない")
  func identifierFormat() {
    let id = CustomPetID()
    #expect(id.rawValue.hasPrefix("custom-"))
    #expect(CustomPetID(rawValue: id.rawValue) == id)
    for invalid in [
      "cat", "custom-", "custom-../../etc", "custom-not-a-uuid",
      "custom-" + UUID().uuidString.uppercased(), "../custom-" + UUID().uuidString.lowercased(),
    ] {
      #expect(CustomPetID(rawValue: invalid) == nil, "\(invalid)")
    }
  }

  // MARK: - 形式

  @Test("形式は先頭のバイトで見分け、PNG・JPEG だけを受け付ける")
  func formatSniffing() {
    #expect(CustomPetImageFormat(sniffing: Self.pngHeader) == .png)
    #expect(CustomPetImageFormat(sniffing: Self.jpegHeader) == .jpeg)
    #expect(CustomPetImageFormat(sniffing: Data("GIF89a".utf8)) == nil)
    #expect(CustomPetImageFormat(sniffing: Data()) == nil)
    #expect(CustomPetImageFormat(sniffing: Data([0x89, 0x50])) == nil)
  }

  // MARK: - 取り込み

  @Test("待機の画像と状態別の画像を縮小して保存し、読み出せる")
  func importsAndReads() throws {
    let processor = StubProcessor()
    let store = makeStore(processor)
    let idle = try file("idle.png", Self.pngHeader + Data([1]))
    let recording = try file("rec.jpg", Self.jpegHeader + Data([2]))

    let id = try store.importPet(images: [.idle: idle, .recording: recording])

    #expect(processor.calls == 2)
    #expect(store.pets() == [id])
    #expect(store.storedMoods(for: id) == [.idle, .recording])
    let edge = CustomPetImageLimits.maximumPixelEdge
    #expect(
      store.imageData(for: id, mood: .recording)
        == Data("normalized:\(edge):".utf8) + Self.jpegHeader + Data([2]))
    // 状態別の画像がなければ待機の画像
    #expect(
      store.imageData(for: id, mood: .failed)
        == Data("normalized:\(edge):".utf8) + Self.pngHeader + Data([1]))
  }

  @Test("待機の画像がなければ取り込まない")
  func requiresIdle() throws {
    let processor = StubProcessor()
    let recording = try file("rec.png", Self.pngHeader)
    #expect(throws: CustomPetImageError.missingIdleImage) {
      try makeStore(processor).importPet(images: [.recording: recording])
    }
    #expect(processor.calls == 0)
    #expect(savedPetFolders().isEmpty)
  }

  @Test("PNG・JPEG でないファイルは、拡張子が png でも拒否する")
  func rejectsUnsupportedFormat() throws {
    let gif = try file("idle.png", Data("GIF89a-not-really-png".utf8))
    #expect(throws: CustomPetImageError.unsupportedFormat) {
      try makeStore(StubProcessor()).importPet(images: [.idle: gif])
    }
    #expect(savedPetFolders().isEmpty)
  }

  @Test("上限より大きいファイルは、読み込む前に拒否する")
  func rejectsTooLargeFile() throws {
    let processor = StubProcessor()
    let large = try file(
      "large.png",
      Self.pngHeader + Data(count: CustomPetImageLimits.maximumFileBytes))
    #expect(throws: CustomPetImageError.fileTooLarge) {
      try makeStore(processor).importPet(images: [.idle: large])
    }
    #expect(processor.calls == 0)
  }

  @Test("読めないファイルは壊れた画像として拒否する")
  func rejectsMissingFile() throws {
    let missing = root.appending(path: "missing.png", directoryHint: .notDirectory)
    #expect(throws: CustomPetImageError.unreadableImage) {
      try makeStore(StubProcessor()).importPet(images: [.idle: missing])
    }
  }

  @Test("フォルダなど通常のファイルでないものは読まない。シンボリックリンクはたどって読む")
  func readsOnlyRegularFiles() throws {
    let folder = root.appending(path: "folder.png", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(throws: CustomPetImageError.unreadableImage) {
      try makeStore(StubProcessor()).importPet(images: [.idle: folder])
    }

    let target = try file("target.png", Self.pngHeader)
    let link = root.appending(path: "link.png", directoryHint: .notDirectory)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    let store = makeStore(StubProcessor())
    let id = try store.importPet(images: [.idle: link])
    #expect(store.storedMoods(for: id) == [.idle])
  }

  @Test("保存できなければ保存の失敗とし、作りかけのフォルダを残さない")
  func saveFailureLeavesNothing() throws {
    // 保存先のフォルダの場所に通常のファイルを置き、フォルダを作れなくする
    let pets = root.appending(path: "Pets", directoryHint: .notDirectory)
    try Data().write(to: pets)
    let idle = try file("idle.png", Self.pngHeader)
    #expect(throws: CustomPetImageError.saveFailed) {
      try makeStore(StubProcessor()).importPet(images: [.idle: idle])
    }
    let entries = try FileManager.default.contentsOfDirectory(
      atPath: root.path(percentEncoded: false))
    #expect(entries.allSatisfy { !$0.hasPrefix(".staging") })
  }

  @Test("1枚でも取り込めなければ、ほかの画像も保存しない")
  func failsAtomically() throws {
    let idle = try file("idle.png", Self.pngHeader)
    let broken = try file("broken.png", Data("broken".utf8))
    #expect(throws: CustomPetImageError.unsupportedFormat) {
      try makeStore(StubProcessor()).importPet(images: [.idle: idle, .failed: broken])
    }
    #expect(savedPetFolders().isEmpty)
  }

  @Test("縮小で読めなかった画像は、理由を壊れた画像にそろえる")
  func processorFailureBecomesUnreadable() throws {
    let processor = StubProcessor(failsWith: CocoaError(.fileReadCorruptFile))
    let idle = try file("idle.png", Self.pngHeader)
    #expect(throws: CustomPetImageError.unreadableImage) {
      try makeStore(processor).importPet(images: [.idle: idle])
    }
    #expect(savedPetFolders().isEmpty)
  }

  @Test(
    "理由の文言にファイル名を出さない",
    arguments: [
      CustomPetImageError.missingIdleImage, .unsupportedFormat, .fileTooLarge, .unreadableImage,
      .saveFailed, .deleteFailed,
    ])
  func messageHasNoFileName(error: CustomPetImageError) {
    #expect(!error.message.isEmpty)
    #expect(!error.message.contains(".png"))
    #expect(!error.message.contains("/"))
  }

  // MARK: - 一覧と削除

  @Test("取り込んだ順に並び、削除すると消える。もうないペットの削除は何もしない")
  func listsAndDeletes() throws {
    let store = makeStore(StubProcessor())
    let idle = try file("idle.png", Self.pngHeader)
    let first = try store.importPet(images: [.idle: idle])
    let second = try store.importPet(images: [.idle: idle])
    // 作成日時の差が小さすぎないよう、日時をはっきり分けてから並びを確かめる
    let pets = root.appending(path: "Pets", directoryHint: .isDirectory)
    for (id, date) in [
      (second, Date(timeIntervalSince1970: 2_000)), (first, Date(timeIntervalSince1970: 1_000)),
    ] {
      try FileManager.default.setAttributes(
        [.creationDate: date],
        ofItemAtPath: pets.appending(path: id.rawValue).path(percentEncoded: false))
    }
    #expect(store.pets() == [first, second])

    try store.delete(first)
    #expect(store.pets() == [second])
    #expect(store.imageData(for: first, mood: .idle) == nil)
    try store.delete(first)
  }

  @Test("保存先がまだなければ一覧は空。待機の画像のないフォルダや知らないフォルダは数えない")
  func ignoresUnknownFolders() throws {
    let store = makeStore(StubProcessor())
    #expect(store.pets().isEmpty)
    let pets = root.appending(path: "Pets", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: pets.appending(path: "other", directoryHint: .isDirectory),
      withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: pets.appending(path: CustomPetID().rawValue, directoryHint: .isDirectory),
      withIntermediateDirectories: true)
    #expect(store.pets().isEmpty)
  }

  // MARK: - ImageIO での縮小

  /// 指定の大きさの単色の画像を作る
  private static func encodedImage(width: Int, height: Int, type: UTType) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
  }

  private static func pixelSize(of png: Data) throws -> (width: Int, height: Int) {
    #expect(CustomPetImageFormat(sniffing: png) == .png)
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return (image.width, image.height)
  }

  @Test("大きい JPEG は長い辺を上限まで縮めて PNG にする")
  func imageIOShrinksLargeImage() throws {
    let jpeg = try Self.encodedImage(width: 1024, height: 512, type: .jpeg)
    let png = try ImageIOPetImageProcessor().normalizedPNG(from: jpeg, maximumPixelEdge: 256)
    let size = try Self.pixelSize(of: png)
    #expect(size.width == 256)
    #expect(size.height == 128)
  }

  @Test("小さい画像は拡大しない")
  func imageIOKeepsSmallImage() throws {
    let source = try Self.encodedImage(width: 40, height: 60, type: .png)
    let png = try ImageIOPetImageProcessor().normalizedPNG(from: source, maximumPixelEdge: 256)
    let size = try Self.pixelSize(of: png)
    #expect(size.width == 40)
    #expect(size.height == 60)
  }

  @Test("先頭だけ PNG の壊れた画像は読めない画像として拒否する")
  func imageIORejectsBrokenImage() throws {
    let processor = ImageIOPetImageProcessor()
    #expect(throws: CustomPetImageError.unreadableImage) {
      try processor.normalizedPNG(
        from: Self.pngHeader + Data("broken".utf8), maximumPixelEdge: 256)
    }
  }

  @Test("写真の向き（EXIF）を反映し、位置情報などの付加情報を残さない")
  func imageIOAppliesOrientationAndDropsMetadata() throws {
    let context = try #require(
      CGContext(
        data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0, green: 0.5, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
    // 6 は「右に 90 度回して表示する」
    let properties: [CFString: Any] = [
      kCGImagePropertyOrientation: 6,
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05"
      ],
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 139.0, kCGImagePropertyGPSLongitudeRef: "E",
      ],
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))

    let png = try ImageIOPetImageProcessor().normalizedPNG(
      from: output as Data, maximumPixelEdge: 256)
    let size = try Self.pixelSize(of: png)
    #expect(size.width == 50)
    #expect(size.height == 100)
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let saved = try #require(
      CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect(saved[kCGImagePropertyGPSDictionary] == nil)
    // ImageIO が書く基本の項目（色空間・縦横）は残るが、撮影日時は残さない
    let exif = saved[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    #expect(exif[kCGImagePropertyExifDateTimeOriginal] == nil)
    #expect((saved[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
  }

  @Test("画素数が上限を超える画像は拒否し、上限ちょうどは受け付ける")
  func imageIORejectsTooManyPixels() throws {
    let image = try Self.encodedImage(width: 100, height: 50, type: .png)
    #expect(throws: CustomPetImageError.fileTooLarge) {
      try ImageIOPetImageProcessor(maximumSourcePixels: 4_999)
        .normalizedPNG(from: image, maximumPixelEdge: 256)
    }
    let png = try ImageIOPetImageProcessor(maximumSourcePixels: 5_000)
      .normalizedPNG(from: image, maximumPixelEdge: 256)
    #expect(try Self.pixelSize(of: png).width == 100)
  }

  @Test("本物の画像を取り込むと、縮小した PNG が保存される")
  func importsRealImage() throws {
    let store = makeStore(ImageIOPetImageProcessor())
    let idle = try file("idle.jpg", try Self.encodedImage(width: 600, height: 300, type: .jpeg))
    let id = try store.importPet(images: [.idle: idle])
    let saved = try #require(store.imageData(for: id, mood: .idle))
    let size = try Self.pixelSize(of: saved)
    #expect(size.width == CustomPetImageLimits.maximumPixelEdge)
  }
}
