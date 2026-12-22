import Foundation
import Testing

@testable import UtterPersistence

/// 共有から翻訳の受け渡し（iTRN-15）。期限付きで置き、1回だけ読んだら消す
struct TranslationShareHandoffStoreTests {
  private let directory = TemporaryDirectory()
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private var store: TranslationShareHandoffStore {
    TranslationShareHandoffStore(directory: directory.url, lifetime: 300)
  }

  private func files() -> [URL] {
    (try? FileManager.default.contentsOfDirectory(
      at: directory.url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))
      ?? []
  }

  @Test("iTRN-15: 置いた文は ID で1回だけ読め、読んだらすぐ消える。ファイル名に本文を含めない")
  func takesOnce() throws {
    let id = try store.save("  Hello world \n", now: now)

    #expect(files().map(\.lastPathComponent) == ["\(id.uuidString).json"])
    #expect(store.take(id, now: now.addingTimeInterval(10)) == .text("Hello world"))
    #expect(store.take(id, now: now.addingTimeInterval(11)) == nil)
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: ID で読むと、前に置いて開かなかったほかの受け渡しも消す")
  func takeRemovesOthers() throws {
    _ = try store.save("old", now: now)
    let id = try store.save("new", now: now.addingTimeInterval(10))

    #expect(store.take(id, now: now.addingTimeInterval(20)) == .text("new"))
    #expect(files().isEmpty)
    #expect(store.takeLatest(now: now.addingTimeInterval(30)) == nil)
  }

  @Test("iTRN-15: 読み終わった ID でもう一度開かれても、後から届いた受け渡しを消さない")
  func missingIDKeepsOthers() throws {
    let used = try store.save("used", now: now)
    #expect(store.take(used, now: now) == .text("used"))
    let id = try store.save("next", now: now)

    #expect(store.take(used, now: now) == nil)
    #expect(store.take(id, now: now) == .text("next"))
  }

  @Test("iTRN-15: 同時に読んでも、受け取れるのは1回だけ")
  func concurrentTakesReturnOnce() async throws {
    let id = try store.save("once", now: now)
    let store = store
    let now = now
    let taken = await withTaskGroup(of: TranslationShareHandoff?.self) { group in
      for index in 0..<8 {
        group.addTask {
          index.isMultiple(of: 2) ? store.take(id, now: now) : store.takeLatest(now: now)
        }
      }
      return await group.reduce(into: []) { $0.append($1) }
    }
    #expect(taken.compactMap { $0 } == [.text("once")])
  }

  @Test("iTRN-15: 期限を過ぎたものは読まずに消す")
  func expires() throws {
    let id = try store.save("Hello", now: now)

    #expect(store.take(id, now: now.addingTimeInterval(301)) == nil)
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 5,000文字を超える文・空の文は置かない")
  func rejectsTooLongOrEmpty() {
    #expect(throws: TranslationShareHandoffStore.SaveError.tooLong) {
      try store.save(
        String(repeating: "a", count: TranslationShareHandoffStore.maxCharacters + 1), now: now)
    }
    #expect(throws: TranslationShareHandoffStore.SaveError.empty) {
      try store.save(" \n", now: now)
    }
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 開けずに利用者が本体アプリを開いたときは、期限内のいちばん新しいものを読み、ほかも消す")
  func takesLatest() throws {
    _ = try store.save("old", now: now)
    _ = try store.save("new", now: now.addingTimeInterval(60))

    #expect(store.takeLatest(now: now.addingTimeInterval(120)) == .text("new"))
    #expect(files().isEmpty)
    #expect(store.takeLatest(now: now.addingTimeInterval(121)) == nil)
  }

  @Test("iTRN-15: 置いた画像は ID で1回だけ読め、読んだら見出しも画像も消える")
  func takesImageOnce() throws {
    let image = Data([0xFF, 0xD8, 0xFF, 0x01])
    let id = try store.saveImage(image, now: now)

    #expect(
      Set(files().map(\.lastPathComponent))
        == ["\(id.uuidString).json", "\(id.uuidString).image"])
    #expect(store.take(id, now: now.addingTimeInterval(10)) == .image(image))
    #expect(store.take(id, now: now.addingTimeInterval(11)) == nil)
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 文と画像が混じっていても、期限内のいちばん新しいものを読む")
  func takesLatestAcrossKinds() throws {
    _ = try store.save("old", now: now)
    _ = try store.saveImage(Data([1, 2]), now: now.addingTimeInterval(60))

    #expect(store.takeLatest(now: now.addingTimeInterval(120)) == .image(Data([1, 2])))
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 期限内の画像が残っていても次を置け、いちばん新しい画像を読む。見出しのない画像は消す")
  func keepsAliveImageOnSave() throws {
    let old = try store.saveImage(Data([1]), now: now)
    let orphan = directory.url.appending(path: "\(UUID().uuidString).image")
    try Data([9]).write(to: orphan)
    let new = try store.saveImage(Data([2]), now: now.addingTimeInterval(60))

    #expect(
      Set(files().map(\.lastPathComponent))
        == Set([old, new].flatMap { ["\($0.uuidString).json", "\($0.uuidString).image"] }))
    #expect(store.takeLatest(now: now.addingTimeInterval(120)) == .image(Data([2])))
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 受け渡しを端末のバックアップに含めない")
  func excludesFromBackup() throws {
    _ = try store.save("Hello", now: now)
    let values = try URL(filePath: directory.url.path())
      .resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true)
  }

  @Test("iTRN-15: 30MB を超える画像・空の画像は置かない。期限を過ぎた画像は見出しごと消す")
  func rejectsLargeImagesAndExpiresThem() throws {
    #expect(throws: TranslationShareHandoffStore.SaveError.imageTooLarge) {
      try store.saveImage(Data(count: TranslationShareHandoffStore.maxImageBytes + 1), now: now)
    }
    #expect(throws: TranslationShareHandoffStore.SaveError.empty) {
      try store.saveImage(Data(), now: now)
    }
    #expect(files().isEmpty)

    _ = try store.saveImage(Data([1]), now: now)
    store.removeExpired(now: now.addingTimeInterval(301))
    #expect(files().isEmpty)
  }

  @Test("iTRN-15: 受け渡しの文字列表現に本文・画像の中身を出さない")
  func descriptionHidesContent() {
    #expect(!String(describing: TranslationShareHandoff.text("secret")).contains("secret"))
    #expect(
      String(describing: TranslationShareHandoff.image(Data([1, 2, 3])))
        == "TranslationShareHandoff.image(bytes: 3)")
  }

  @Test("iTRN-15: 置くときに、期限を過ぎた受け渡しを消す")
  func removesExpiredOnSave() throws {
    _ = try store.save("old", now: now)
    let id = try store.save("new", now: now.addingTimeInterval(400))

    #expect(files().map(\.lastPathComponent) == ["\(id.uuidString).json"])
  }
}
