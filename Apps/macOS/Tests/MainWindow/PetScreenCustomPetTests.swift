import Foundation
import Synchronization
import Testing
import UtterCore
import UtterPersistence

/// ペット画面の自作のペットの取り込み・選択・削除（PET-02, #323）
@MainActor
struct PetScreenCustomPetTests {
  /// 自作のペットの保存先の代わり。取り込み・削除の失敗を選べる
  private final class StubLibrary: CustomPetLibrary {
    private struct State {
      var pets: [CustomPetID] = []
      var importedURLs: [[PetMood: URL]] = []
      var importError: CustomPetImageError?
      var failsImportWithOtherError = false
      var deleteError: CustomPetImageError?
      var deletesBeforeFailing = false
      var blocksImport = false
    }

    private let state = Mutex(State())
    /// `blockImports()` の後の取り込みは、`releaseImport()` まで止まる
    private let importGate = DispatchSemaphore(value: 0)

    func blockImports() {
      state.withLock { $0.blocksImport = true }
    }

    func releaseImport() {
      importGate.signal()
    }

    init(pets: [CustomPetID] = []) {
      state.withLock { $0.pets = pets }
    }

    var importedURLs: [[PetMood: URL]] { state.withLock { $0.importedURLs } }

    func failImport(with error: CustomPetImageError) {
      state.withLock { $0.importError = error }
    }

    func failImportWithOtherError() {
      state.withLock { $0.failsImportWithOtherError = true }
    }

    func add(_ id: CustomPetID) {
      state.withLock { $0.pets.append(id) }
    }

    func failDelete(with error: CustomPetImageError, afterRemoving: Bool = false) {
      state.withLock {
        $0.deleteError = error
        $0.deletesBeforeFailing = afterRemoving
      }
    }

    func pets() -> [CustomPetID] { state.withLock { $0.pets } }

    func importPet(images: [PetMood: URL]) throws -> CustomPetID {
      let blocks = state.withLock { state in
        state.importedURLs.append(images)
        return state.blocksImport
      }
      if blocks { importGate.wait() }
      return try state.withLock { state in
        if let error = state.importError { throw error }
        if state.failsImportWithOtherError { throw CocoaError(.fileWriteUnknown) }
        let id = CustomPetID()
        state.pets.append(id)
        return id
      }
    }

    func delete(_ id: CustomPetID) throws {
      try state.withLock { state in
        if let error = state.deleteError {
          // 途中まで消えて一覧から外れてから失敗する
          if state.deletesBeforeFailing { state.pets.removeAll { $0 == id } }
          throw error
        }
        state.pets.removeAll { $0 == id }
      }
    }
  }

  /// 削除したら捨てたかを確かめるための読み先
  private final class CountingReader: CustomPetImageReading {
    private let reads = Mutex(0)
    var readCount: Int { reads.withLock { $0 } }

    func imageData(for id: CustomPetID, mood: PetMood) -> Data? {
      reads.withLock { $0 += 1 }
      return nil
    }
  }

  private let suite: TestDefaults
  private let store: AppSettingsStore
  private let image = URL(filePath: "/tmp/選んだ画像.png")

  init() throws {
    suite = try TestDefaults()
    store = AppSettingsStore(defaults: suite.defaults)
  }

  @Test("取り込んだ画像を待機の画像にしてペットを足し、そのペットを選んで保存する")
  func importSelectsNewPet() async throws {
    let library = StubLibrary()
    var savedCount = 0
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil),
      onSaved: { savedCount += 1 })

    await model.importCustomPet(from: image)

    #expect(library.importedURLs == [[.idle: image]])
    let id = try #require(model.customPets.first)
    #expect(model.customPets.count == 1)
    #expect(model.state.custom == id)
    #expect(store.load().petID == id.rawValue)
    #expect(model.state.selectedKind(customPets: model.customPets) == nil)
    #expect(model.state.selectedCustom(customPets: model.customPets) == id)
    #expect(model.customPetError == nil)
    #expect(model.isImporting == false)
    #expect(savedCount == 1)
  }

  @Test("取り込みに失敗したら、ファイル名を出さずに理由だけを出し、選んでいるペットは変えない")
  func importFailureShowsReason() async {
    let library = StubLibrary()
    library.failImport(with: .unsupportedFormat)
    var savedCount = 0
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil),
      onSaved: { savedCount += 1 })

    await model.importCustomPet(from: image)

    #expect(model.customPetError == CustomPetImageError.unsupportedFormat.message)
    #expect(model.customPets.isEmpty)
    #expect(model.state.kind == .cat)
    #expect(savedCount == 0)

    // 次の操作で理由を消す
    model.reload()
    #expect(model.customPetError == nil)
  }

  @Test("一覧から自作のペットと組み込みのペットを選び直せる")
  func selectsBetweenCustomAndBuiltIn() {
    let id = CustomPetID()
    let model = PetScreenModel(
      store: store, library: StubLibrary(pets: [id]), imageCache: CustomPetImageCache(reader: nil))
    #expect(model.customPets == [id])
    #expect(model.customPetName(id) == "自作 1")

    model.selectCustom(id)
    #expect(store.load().petID == id.rawValue)
    #expect(model.state.selectedKind(customPets: model.customPets) == nil)

    model.select(.dog)
    #expect(store.load().petID == "dog")
    #expect(model.state.selectedKind(customPets: model.customPets) == .dog)
    #expect(model.state.selectedCustom(customPets: model.customPets) == nil)
  }

  @Test("選んでいる自作のペットを削除すると、画像を捨て、ねこを選び直す")
  func deletingSelectedPetFallsBackToCat() {
    let id = CustomPetID()
    let reader = CountingReader()
    let cache = CustomPetImageCache(reader: reader)
    let model = PetScreenModel(store: store, library: StubLibrary(pets: [id]), imageCache: cache)
    model.selectCustom(id)
    _ = cache.image(for: id, mood: .idle)
    let reads = reader.readCount

    model.deleteCustom(id)

    #expect(model.customPets.isEmpty)
    #expect(store.load().petID == PetKind.cat.rawValue)
    #expect(model.state.selectedKind(customPets: model.customPets) == .cat)
    // 捨てたので、次に描くときは読み直す
    _ = cache.image(for: id, mood: .idle)
    #expect(reader.readCount > reads)
  }

  @Test("選んでいない自作のペットを削除しても、選んでいるペットは変えない")
  func deletingOtherPetKeepsSelection() {
    let selected = CustomPetID()
    let other = CustomPetID()
    let model = PetScreenModel(
      store: store, library: StubLibrary(pets: [selected, other]),
      imageCache: CustomPetImageCache(reader: nil))
    model.selectCustom(selected)

    model.deleteCustom(other)

    #expect(model.customPets == [selected])
    #expect(store.load().petID == selected.rawValue)
  }

  @Test("削除に失敗したら理由を出し、一覧も選んでいるペットも変えない")
  func deleteFailureShowsReason() {
    let id = CustomPetID()
    let library = StubLibrary(pets: [id])
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    model.selectCustom(id)
    library.failDelete(with: .deleteFailed)

    model.deleteCustom(id)

    #expect(model.customPetError == CustomPetImageError.deleteFailed.message)
    #expect(model.customPets == [id])
    #expect(store.load().petID == id.rawValue)
  }

  @Test("保存先を用意できなければ自作のペットを扱わず、取り込みもしない")
  func withoutLibrary() async {
    let model = PetScreenModel(store: store, imageCache: CustomPetImageCache(reader: nil))
    #expect(model.canUseCustomPets == false)
    await model.importCustomPet(from: image)
    #expect(model.customPets.isEmpty)
    #expect(model.customPetError == nil)
  }

  @Test("一覧にない自作のペットの識別子は、描くときと同じくねこを選んでいることにする")
  func missingCustomPetShowsCat() {
    var settings = AppSettings()
    settings.petID = CustomPetID().rawValue
    let state = PetScreenState(settings: settings)
    #expect(state.selectedKind(customPets: []) == .cat)
    #expect(state.selectedCustom(customPets: []) == nil)
  }

  @Test(
    "理由の文言には、選んだファイルの名前も拡張子も入らない",
    arguments: [
      CustomPetImageError.missingIdleImage, .unsupportedFormat, .fileTooLarge, .unreadableImage,
      .saveFailed, .deleteFailed,
    ])
  func reasonHasNoFileName(error: CustomPetImageError) async {
    let library = StubLibrary()
    library.failImport(with: error)
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    await model.importCustomPet(from: image)
    let message = model.customPetError ?? ""
    #expect(!message.isEmpty)
    #expect(!message.contains(image.lastPathComponent))
    #expect(!message.contains(".png"))
  }

  @Test("理由の分からない失敗は、保存の失敗として出す")
  func otherImportErrorBecomesSaveFailed() async {
    let library = StubLibrary()
    library.failImportWithOtherError()
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    await model.importCustomPet(from: image)
    #expect(model.customPetError == CustomPetImageError.saveFailed.message)
  }

  @Test("組み込みのペットを選ぶと、失敗の理由を消す")
  func selectingBuiltInClearsError() async {
    let library = StubLibrary()
    library.failImport(with: .unreadableImage)
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    await model.importCustomPet(from: image)
    #expect(model.customPetError != nil)
    model.select(.chick)
    #expect(model.customPetError == nil)
  }

  @Test("保存先がないときの削除は何もしない")
  func deleteWithoutLibrary() {
    let id = CustomPetID()
    let model = PetScreenModel(store: store, imageCache: CustomPetImageCache(reader: nil))
    model.deleteCustom(id)
    #expect(model.customPetError == nil)
    #expect(model.customPets.isEmpty)
  }

  @Test("読み直すと、ほかで増えた自作のペットも一覧に出る")
  func reloadRereadsPets() {
    let library = StubLibrary()
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    let id = CustomPetID()
    library.add(id)
    #expect(model.customPets.isEmpty)
    model.reload()
    #expect(model.customPets == [id])
  }

  @Test("途中まで消えて一覧から外れてから失敗したら、理由を出したうえで、画像を捨ててねこを選び直す")
  func partialDeletionCleansUp() {
    let id = CustomPetID()
    let reader = CountingReader()
    let cache = CustomPetImageCache(reader: reader)
    let library = StubLibrary(pets: [id])
    let model = PetScreenModel(store: store, library: library, imageCache: cache)
    model.selectCustom(id)
    _ = cache.image(for: id, mood: .idle)
    let reads = reader.readCount
    library.failDelete(with: .deleteFailed, afterRemoving: true)

    model.deleteCustom(id)

    #expect(model.customPetError == CustomPetImageError.deleteFailed.message)
    #expect(model.customPets.isEmpty)
    #expect(store.load().petID == PetKind.cat.rawValue)
    _ = cache.image(for: id, mood: .idle)
    #expect(reader.readCount > reads)
  }

  @Test("同じ文言の失敗が続いても、失敗の回数は増える（読み上げ直すため）")
  func repeatedFailureIncrementsCount() async {
    let library = StubLibrary()
    library.failImport(with: .unsupportedFormat)
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    await model.importCustomPet(from: image)
    let first = model.customPetErrorCount
    await model.importCustomPet(from: image)
    #expect(model.customPetError == CustomPetImageError.unsupportedFormat.message)
    #expect(model.customPetErrorCount == first + 1)
  }

  @Test("取り込みの間に選び直したら、同じペットに戻しても、取り込んだペットで上書きしない")
  func reselectingDuringImportKeepsSelection() async throws {
    let library = StubLibrary()
    library.blockImports()
    let model = PetScreenModel(
      store: store, library: library, imageCache: CustomPetImageCache(reader: nil))
    let importing = Task { await model.importCustomPet(from: image) }
    // 取り込みが始まるまで待つ
    while library.importedURLs.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    model.select(.dog)
    model.select(.cat)
    library.releaseImport()
    await importing.value

    #expect(model.customPets.count == 1)
    #expect(store.load().petID == PetKind.cat.rawValue)
  }
}
