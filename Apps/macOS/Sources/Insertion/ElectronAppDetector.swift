import Foundation

/// アプリが Electron 製かを、アプリの束の中の `Electron Framework.framework` の有無で判定する（INS-01, 7章）。
///
/// Electron 製のアプリは AX ツリーを公開しないことがあり、入力欄が取れないときにアプリの要素を入力対象にするかの判断に使う
/// （`FocusedElementLookup`）。束の場所ごとに結果を覚え、録音のたびにファイルを調べ直さない。
@MainActor
final class ElectronAppDetector {
  static let frameworkPath = "Contents/Frameworks/Electron Framework.framework"

  private let fileExists: (String) -> Bool
  private var cache: [String: Bool] = [:]

  init(fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
    self.fileExists = fileExists
  }

  /// `bundleURL` のアプリが Electron 製か。束の場所が分からなければ `false`
  func isElectron(bundleURL: URL?) -> Bool {
    guard let bundleURL, bundleURL.isFileURL else { return false }
    let key = bundleURL.standardizedFileURL.path
    if let cached = cache[key] { return cached }
    let result = fileExists(
      bundleURL.appending(path: Self.frameworkPath, directoryHint: .isDirectory).path)
    cache[key] = result
    return result
  }
}
