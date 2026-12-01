import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import UtterCore
import UtterPersistence

/// 自作のペットの描き方（PET-02, #333）
struct CustomPetArtworkTests {
  /// 状態ごとの画像を返す。待機の画像への切り替えは本物のストアと同じにする。読んだ回数も数える
  private final class StubReader: CustomPetImageReading {
    private let images: [PetMood: Data]
    private let reads = Mutex(0)

    init(_ images: [PetMood: Data]) {
      self.images = images
    }

    var readCount: Int { reads.withLock { $0 } }

    func imageData(for id: CustomPetID, mood: PetMood) -> Data? {
      reads.withLock { $0 += 1 }
      return images[mood] ?? images[.idle]
    }
  }

  /// 指定の大きさの PNG
  private static func png(width: Int, height: Int) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
  }

  private static func width(of artwork: PetArtwork) -> Int? {
    if case .image(let image) = artwork { image.width } else { nil }
  }

  @Test("組み込みのペットは、自作のペットの画像を読まずに描く")
  func builtInPet() {
    let reader = StubReader([:])
    let artwork = PetArtwork.resolve(
      kind: .dog, custom: nil, mood: .recording, cache: CustomPetImageCache(reader: reader))
    #expect(artwork == .figure(.dog))
    #expect(reader.readCount == 0)
  }

  @Test("状態別の画像があればその画像、なければ待機の画像で描く", arguments: PetMood.allCases)
  func choosesImageForMood(mood: PetMood) throws {
    // 幅で画像を見分ける（待機 10、録音中 20、失敗 30）
    let reader = StubReader([
      .idle: try Self.png(width: 10, height: 10),
      .recording: try Self.png(width: 20, height: 10),
      .failed: try Self.png(width: 30, height: 10),
    ])
    let artwork = PetArtwork.resolve(
      kind: .cat, custom: CustomPetID(), mood: mood, cache: CustomPetImageCache(reader: reader))
    let expected =
      switch mood {
      case .recording: 20
      case .failed: 30
      default: 10
      }
    #expect(Self.width(of: artwork) == expected)
  }

  @Test("画像が読めなければ組み込みのペットに戻す")
  func fallsBackWhenUnreadable() {
    let id = CustomPetID()
    // 画像がない
    #expect(
      PetArtwork.resolve(
        kind: .cat, custom: id, mood: .idle, cache: CustomPetImageCache(reader: StubReader([:])))
        == .figure(.cat))
    // 画像として読めない
    #expect(
      PetArtwork.resolve(
        kind: .cat, custom: id, mood: .idle,
        cache: CustomPetImageCache(reader: StubReader([.idle: Data("broken".utf8)])))
        == .figure(.cat))
    // 保存先を用意できなかった
    #expect(
      PetArtwork.resolve(
        kind: .cat, custom: id, mood: .idle, cache: CustomPetImageCache(reader: nil))
        == .figure(.cat))
  }

  @Test("同じペットは一度だけ読み、読めなかったことも覚える。捨てると読み直す")
  func cachesReads() throws {
    let id = CustomPetID()
    let reader = StubReader([.idle: try Self.png(width: 10, height: 10)])
    let cache = CustomPetImageCache(reader: reader)
    _ = cache.image(for: id, mood: .idle)
    let firstReads = reader.readCount
    _ = cache.image(for: id, mood: .recording)
    #expect(reader.readCount == firstReads)

    let missing = CustomPetID()
    let empty = StubReader([:])
    let emptyCache = CustomPetImageCache(reader: empty)
    #expect(emptyCache.image(for: missing, mood: .done) == nil)
    #expect(emptyCache.image(for: missing, mood: .idle) == nil)
    #expect(empty.readCount == 1)

    let readsBeforeInvalidate = reader.readCount
    cache.invalidate(id)
    _ = cache.image(for: id, mood: .idle)
    #expect(reader.readCount > readsBeforeInvalidate)
  }

  @Test("本物のストアに取り込んだ画像を読んで描く")
  func readsFromStore() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "CustomPetArtworkTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appending(path: "idle.png", directoryHint: .notDirectory)
    try Self.png(width: 40, height: 20).write(to: source)
    let store = CustomPetImageStore(
      directory: root.appending(path: "Pets", directoryHint: .isDirectory),
      processor: ImageIOPetImageProcessor())
    let id = try store.importPet(images: [.idle: source])

    let artwork = PetArtwork.resolve(
      kind: .cat, custom: id, mood: .refining, cache: CustomPetImageCache(reader: store))
    #expect(Self.width(of: artwork) == 40)
  }

  @Test("自作のペットを選んでいると、HUD の横と画面の隅に自作のペットの識別子を渡す")
  func settingsCarryCustomPet() {
    let id = CustomPetID()
    let besideHUD = HUDAppearance(
      settings: AppSettings(petEnabled: true, petID: id.rawValue, petPlacement: .besideHUD))
    #expect(besideHUD.pet?.custom == id)
    #expect(besideHUD.pet?.kind == .cat)

    let corner = PetCornerSettings(
      settings: AppSettings(petEnabled: true, petID: id.rawValue, petPlacement: .screenCorner))
    #expect(corner?.custom == id)

    let builtIn = HUDAppearance(
      settings: AppSettings(petEnabled: true, petID: "dog", petPlacement: .besideHUD))
    #expect(builtIn.pet?.custom == nil)
  }

  @Test("状態別の画像が壊れていれば、その状態は待機の画像で描く")
  func brokenMoodImageUsesIdle() throws {
    let reader = StubReader([
      .idle: try Self.png(width: 10, height: 10), .recording: Data("broken".utf8),
    ])
    let artwork = PetArtwork.resolve(
      kind: .cat, custom: CustomPetID(), mood: .recording,
      cache: CustomPetImageCache(reader: reader))
    #expect(Self.width(of: artwork) == 10)
  }

  @Test("一度読んだペットは、後で画像が消えても状態によって組み込みのペットと入れ替わらない")
  func readsAllMoodsAtOnce() throws {
    let id = CustomPetID()
    let reader = StubReader([.idle: try Self.png(width: 10, height: 10)])
    let cache = CustomPetImageCache(reader: reader)
    _ = cache.image(for: id, mood: .idle)
    let reads = reader.readCount
    // 最初の1回で全部の状態を読み、後からは読まない
    for mood in PetMood.allCases {
      #expect(cache.image(for: id, mood: mood)?.width == 10)
    }
    #expect(reader.readCount == reads)
  }

  @Test("捨てるのは指定したペットの結果だけ")
  func invalidateKeepsOthers() throws {
    let first = CustomPetID()
    let second = CustomPetID()
    let reader = StubReader([.idle: try Self.png(width: 10, height: 10)])
    let cache = CustomPetImageCache(reader: reader)
    _ = cache.image(for: first, mood: .idle)
    _ = cache.image(for: second, mood: .idle)
    let reads = reader.readCount
    cache.invalidate(first)
    _ = cache.image(for: second, mood: .idle)
    #expect(reader.readCount == reads)
    _ = cache.image(for: first, mood: .idle)
    #expect(reader.readCount > reads)
  }

  @Test("画面の隅に出す内容に、自作のペットの識別子が渡る")
  func cornerDisplayCarriesCustomPet() {
    let id = CustomPetID()
    let settings = PetCornerSettings(
      kind: .cat, size: .medium, onlyWhileActive: false, custom: id)
    var state = PetCornerState()
    state.apply(.show(.recording), settings: { settings })
    #expect(state.display?.custom == id)
  }
}
