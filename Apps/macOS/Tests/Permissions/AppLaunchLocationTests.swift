import Foundation
import Synchronization
import Testing
import UtterCore

/// パスごとのファイルの実体の代わり。テストの途中で移動・削除・作り直しを表す
final class StubFileIdentities: Sendable {
  private let identities: Mutex<[String: AppLaunchLocation.FileIdentity]>

  init(_ identities: [String: AppLaunchLocation.FileIdentity] = [:]) {
    self.identities = Mutex(identities)
  }

  subscript(path: String) -> AppLaunchLocation.FileIdentity? {
    get { identities.withLock { $0[path] } }
    set { identities.withLock { $0[path] = newValue } }
  }
}

extension AppLaunchLocation {
  /// `stub()` の既定のアプリの実体
  static let stubIdentity = FileIdentity(volume: 1, file: 100)

  /// 起動した場所にアプリがあり続けるもの（テスト用）
  static func stub(
    bundlePath: String = "/Applications/utter.app",
    files: StubFileIdentities = StubFileIdentities(["/Applications/utter.app": stubIdentity])
  ) -> AppLaunchLocation {
    AppLaunchLocation(bundlePath: bundlePath) { files[$0] }
  }
}

/// 起動したアプリがその場所からなくなったかの判定（#391）
struct AppLaunchLocationTests {
  private let path = "/Users/me/Applications/utter.app"
  private let launched = AppLaunchLocation.FileIdentity(volume: 1, file: 100)

  @Test("PERM-02 / #391: 起動した場所に同じアプリがあれば、なくなったとはしない")
  func presentWhenUnchanged() {
    let files = StubFileIdentities([path: launched])
    let location = AppLaunchLocation.stub(bundlePath: path, files: files)

    #expect(!location.isMissing)
  }

  @Test("PERM-02 / #391: 起動した後にアプリが移動・削除されたら、なくなったとする")
  func missingWhenRemoved() {
    let files = StubFileIdentities([path: launched])
    let location = AppLaunchLocation.stub(bundlePath: path, files: files)

    files[path] = nil

    #expect(location.isMissing)
  }

  @Test("PERM-02 / #391: 同じパスに別のアプリが作り直されたら（ビルドフォルダを消して再ビルドした等）、なくなったとする")
  func missingWhenReplacedAtSamePath() {
    let files = StubFileIdentities([path: launched])
    let location = AppLaunchLocation.stub(bundlePath: path, files: files)

    files[path] = AppLaunchLocation.FileIdentity(volume: 1, file: 200)

    #expect(location.isMissing)
  }

  @Test("PERM-02 / #391: アプリを残したまま実行ファイルが差し替わったら（同じ場所に再ビルドした等）、なくなったとする")
  func missingWhenExecutableReplaced() {
    let executable = path + "/Contents/MacOS/utter"
    let launchedExecutable = AppLaunchLocation.FileIdentity(volume: 1, file: 101)
    let files = StubFileIdentities([path: launched, executable: launchedExecutable])
    let location = AppLaunchLocation(bundlePath: path, executablePath: executable) { files[$0] }

    files[executable] = AppLaunchLocation.FileIdentity(volume: 1, file: 300)

    #expect(location.isMissing)
  }

  @Test(
    "PERM-02 / #391: ゴミ箱の中から起動しているときは、なくなったとする",
    arguments: ["/Users/me/.Trash/build/utter.app", "/Volumes/Work/.Trashes/501/utter.app"])
  func missingWhenInTrash(trashed: String) {
    let files = StubFileIdentities([trashed: launched])
    let location = AppLaunchLocation.stub(bundlePath: trashed, files: files)

    #expect(location.isMissing)
  }

  @Test(
    "PERM-02 / #391: ゴミ箱に似た名前のフォルダは、ゴミ箱とはしない",
    arguments: ["/Users/me/Trash/utter.app", "/Users/me/.TrashOld/utter.app", "/Users/.Trash.app"])
  func notTrashForSimilarNames(path: String) {
    let files = StubFileIdentities([path: launched])
    let location = AppLaunchLocation.stub(bundlePath: path, files: files)

    #expect(!location.isMissing)
  }

  @Test("PERM-02 / #391: ゴミ箱の中から起動していれば、起動したときに実体を取れなくてもなくなったとする")
  func missingInTrashWithoutLaunchIdentity() {
    let location = AppLaunchLocation.stub(
      bundlePath: "/Users/me/.Trash/utter.app", files: StubFileIdentities())

    #expect(location.isMissing)
  }

  @Test("PERM-02 / #391: 起動したときに実体を取れなければ、確かめない（なくなったとはしない）")
  func notCheckedWithoutLaunchIdentity() {
    let files = StubFileIdentities()
    let location = AppLaunchLocation.stub(bundlePath: path, files: files)

    files[path] = launched

    #expect(!location.isMissing)
  }

  @Test("PERM-02 / #391: 実際のファイルで、移動したら・同じパスに作り直したらなくなったとする")
  func realFileSystem() throws {
    let root = FileManager.default.temporaryDirectory
    let name = "AppLaunchLocationTests-\(UUID().uuidString)"
    let directory = root.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = directory.appending(path: "utter.app", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)

    let location = AppLaunchLocation(bundlePath: app.path) { Self.identity(atPath: $0) }
    #expect(!location.isMissing)

    let moved = directory.appending(path: "moved.app", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: app, to: moved)
    #expect(location.isMissing)

    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
    #expect(location.isMissing)
  }

  private static func identity(atPath path: String) -> AppLaunchLocation.FileIdentity? {
    AppLaunchLocation.fileIdentity(atPath: path)
  }

  @Test("PERM-02 / #391: 案内に再起動と、権限ごとの直し方（一覧からの削除と追加・マイクのオフとオン）がある")
  func guidanceText() {
    #expect(AppLaunchLocation.missingGuidance.contains("起動し直して"))
    #expect(AppLaunchLocation.missingGuidance.contains("アクセシビリティ・入力監視は"))
    #expect(AppLaunchLocation.missingGuidance.contains("追加し直し"))
    #expect(AppLaunchLocation.missingGuidance.contains("マイクはオフにしてからオンにし直して"))
  }
}

/// 権限オンボーディングの、起動したアプリの場所の案内（#391）
@MainActor
struct PermissionOnboardingLaunchLocationTests {
  private let suite: TestDefaults
  private let path = "/Applications/utter.app"

  init() throws {
    suite = try TestDefaults()
  }

  private func makeModel(
    access: StubPermissionAccess, files: StubFileIdentities
  ) -> PermissionOnboardingModel {
    PermissionOnboardingModel(
      configuration: .phase0Pending, access: access,
      defaults: PermissionDefaults(defaults: suite.defaults),
      launchLocation: .stub(bundlePath: path, files: files))
  }

  private func accessibilityState(_ model: PermissionOnboardingModel)
    -> PermissionOnboardingStep.State?
  {
    model.onboarding.steps.first { $0.permission == .accessibility }?.state
  }

  @Test("PERM-02 / #391: アプリが起動した場所にあれば案内を出さず、許可の取り消しはこれまでどおり示す")
  func revokedWhilePresent() {
    let access = StubPermissionAccess(PermissionSnapshot([.accessibility: .granted]))
    let files = StubFileIdentities([path: AppLaunchLocation.FileIdentity(volume: 1, file: 1)])
    let model = makeModel(access: access, files: files)
    model.refresh()

    access.snapshot = PermissionSnapshot([.accessibility: .denied])
    model.refresh()

    #expect(!model.isLaunchLocationMissing)
    #expect(accessibilityState(model) == .needed(.openSystemSettings, wasRevoked: true))
  }

  @Test("PERM-02 / #391: アプリがなくなったら案内を出し、許可されていないことを「取り消された」とは示さない")
  func missingSuppressesRevoked() {
    let access = StubPermissionAccess(PermissionSnapshot([.accessibility: .granted]))
    let files = StubFileIdentities([path: AppLaunchLocation.FileIdentity(volume: 1, file: 1)])
    let model = makeModel(access: access, files: files)
    model.refresh()

    files[path] = nil
    access.snapshot = PermissionSnapshot([.accessibility: .denied])
    model.refresh()

    #expect(model.isLaunchLocationMissing)
    #expect(accessibilityState(model) == .needed(.openSystemSettings, wasRevoked: false))
  }
}
