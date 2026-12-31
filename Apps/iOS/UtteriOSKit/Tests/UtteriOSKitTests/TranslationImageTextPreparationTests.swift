import Foundation
import ImageIO
import Testing

@testable import UtteriOSKit

/// 画像を翻訳（iTRN-11）の文字認識の準備。文字認識は Stub に置き換える（本物の準備は時間がかかるため、テストでは動かさない）
@MainActor
struct TranslationImageTextPreparationTests {
  private actor CountingReader: TranslationImageTextReading {
    struct Unreadable: Error {}
    private(set) var images: [Data] = []
    private let lines: [String]?

    init(lines: [String]?) { self.lines = lines }

    func readLines(in data: Data) async throws -> [String] {
      images.append(data)
      guard let lines else { throw Unreadable() }
      return lines
    }
  }

  private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
    let name = "TranslationImageTextPreparationTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try await body(defaults)
  }

  @Test("iTRN-11: 起動時は、アプリか OS が替わったときだけ準備する")
  func preparesAtLaunchOncePerEnvironment() async throws {
    try await withDefaults { defaults in
      let reader = CountingReader(lines: ["見本"])
      let count = TranslationImageTextPreparation.samples.count
      let first = TranslationImageTextPreparation(
        reader: reader, defaults: defaults, environment: "A")
      #expect(await first.prepareAtLaunch())
      #expect(await reader.images.count == count)
      // 日がたっていても、起動だけでは準備し直さない
      let later = TranslationImageTextPreparation(
        reader: reader, defaults: defaults, environment: "A", now: { .distantFuture })
      #expect(await !later.prepareAtLaunch())
      #expect(await reader.images.count == count)
      let updated = TranslationImageTextPreparation(
        reader: reader, defaults: defaults, environment: "B")
      #expect(await updated.prepareAtLaunch())
      #expect(await reader.images.count == count * 2)
    }
  }

  @Test("iTRN-11: 翻訳の画面を開いたときは、前の準備から1日たっていれば準備し直す")
  func preparesOnOpenOncePerDay() async throws {
    try await withDefaults { defaults in
      let start = Date(timeIntervalSince1970: 1_800_000_000)
      @MainActor func opened(after seconds: TimeInterval) async -> Bool {
        await TranslationImageTextPreparation(
          reader: CountingReader(lines: ["見本"]), defaults: defaults, environment: "A",
          now: { start.addingTimeInterval(seconds) }
        ).prepareOnOpen()
      }
      let day = TranslationImageTextPreparation.interval
      #expect(await opened(after: 0))
      #expect(await !opened(after: day - 1))
      #expect(await opened(after: day))
      #expect(await !opened(after: day + 1))
      // 時計を戻したとき
      #expect(await opened(after: 0))
    }
  }

  @Test("iTRN-11: 準備の途中で翻訳の画面を開いても、重ねて読まない")
  func doesNotOverlap() async throws {
    try await withDefaults { defaults in
      let reader = ReentrantReader()
      let preparation = TranslationImageTextPreparation(
        reader: reader, defaults: defaults, environment: "A")
      await reader.onRead { await preparation.prepareOnOpen() }
      #expect(await preparation.prepareAtLaunch())
      let samples = TranslationImageTextPreparation.samples.count
      #expect(await reader.overlapped == Array(repeating: false, count: samples))
    }
  }

  /// 読んでいる途中で、もう一度準備を頼む Stub
  private actor ReentrantReader: TranslationImageTextReading {
    private(set) var overlapped: [Bool] = []
    private var action: (@Sendable () async -> Bool)?

    func onRead(_ action: @escaping @Sendable () async -> Bool) { self.action = action }

    func readLines(in data: Data) async throws -> [String] {
      if let action { overlapped.append(await action()) }
      return ["見本"]
    }
  }

  @Test("iTRN-11: 読めなかったら済んだと記録せず、次の機会にやり直す", arguments: [nil, []] as [[String]?])
  func retriesAfterFailure(lines: [String]?) async throws {
    try await withDefaults { defaults in
      let failing = TranslationImageTextPreparation(
        reader: CountingReader(lines: lines), defaults: defaults, environment: "A")
      #expect(await !failing.prepareAtLaunch())
      let working = TranslationImageTextPreparation(
        reader: CountingReader(lines: ["見本"]), defaults: defaults, environment: "A")
      #expect(await working.prepareOnOpen())
    }
  }

  @Test("iTRN-11: 見本は画像として読める")
  func samplesAreImages() throws {
    for sample in TranslationImageTextPreparation.samples {
      let data = try #require(TranslationImageTextPreparation.image(of: sample))
      let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
      #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 480)
    }
  }
}
