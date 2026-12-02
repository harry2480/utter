import Foundation

/// 結果の JSON の書き出し先の検査と書き出し。
///
/// 結果は発話本文と整形結果を含むため、リポジトリに入らないよう git の作業ツリーの外に限る。
/// 既にあるファイル（シンボリックリンクを含む）は上書きせず、所有者だけが読めるファイルとして新しく作る。
public enum OutputLocation {
  /// この道具のソースが置かれたリポジトリのルート（ビルドした時点のパス）。`.git` が見つからなくても拒否するため
  public static let buildRepositoryRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // Sources/CloudRefinementEval
    .deletingLastPathComponent()  // Sources
    .deletingLastPathComponent()  // Verification/CloudRefinementEval
    .deletingLastPathComponent()  // Verification
    .deletingLastPathComponent()

  /// 書き出し先を検査し、シンボリックリンクを解決した絶対パスを返す。ファイルは作らない。
  ///
  /// - Parameters:
  ///   - path: 引数で渡されたパス（相対パスは `currentDirectory` から解決する）
  ///   - repositoryRoots: 中に書いてはいけないディレクトリ（既定はこの道具のリポジトリ）。
  ///     これとは別に、親ディレクトリから上に `.git` があれば git の作業ツリーの中として拒否する
  public static func validate(
    _ path: String,
    currentDirectory: String,
    repositoryRoots: [URL] = [buildRepositoryRoot]
  ) throws(OutputLocationError) -> URL {
    let givenName = path.split(separator: "/").last.map(String.init) ?? ""
    guard !path.hasSuffix("/"), !givenName.isEmpty, givenName != ".", givenName != ".." else {
      throw .notAFile
    }
    let url = URL(
      fileURLWithPath: path, relativeTo: URL(fileURLWithPath: currentDirectory, isDirectory: true)
    ).standardizedFileURL
    let name = url.lastPathComponent
    let parent = url.deletingLastPathComponent()
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw .parentDirectoryMissing
    }
    let resolvedParent = parent.resolvingSymlinksInPath().standardizedFileURL
    let destination = resolvedParent.appending(path: name, directoryHint: .notDirectory)

    for root in repositoryRoots {
      let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
      if isSame(destination, orInside: resolvedRoot) {
        throw .insideRepository
      }
    }
    if containsGitWorkTree(resolvedParent) {
      throw .insideRepository
    }
    // シンボリックリンク（リンク先がなくても）を含め、既にあるものは上書きしない
    if (try? FileManager.default.attributesOfItem(atPath: destination.path)) != nil {
      throw .alreadyExists
    }
    return destination
  }

  /// 検査済みの書き出し先に、所有者だけが読み書きできる新しいファイルとして書く。
  ///
  /// 既にある（検査の後に作られた）ファイルやシンボリックリンクには書かない（`O_EXCL | O_NOFOLLOW`）。
  public static func write(_ data: Data, to destination: URL) throws(OutputLocationError) {
    let descriptor = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else {
      throw errno == EEXIST ? .alreadyExists : .cannotWrite(code: errno)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: data)
      try handle.close()
    } catch {
      throw .cannotWrite(code: Int32((error as NSError).code))
    }
  }

  /// `url` が `directory` と同じか、その中か（大文字・小文字を区別しないファイルシステムに合わせて区別しない）
  static func isSame(_ url: URL, orInside directory: URL) -> Bool {
    let target = url.pathComponents.map { $0.lowercased() }
    let base = directory.pathComponents.map { $0.lowercased() }
    return target.count >= base.count && Array(target.prefix(base.count)) == base
  }

  /// `directory` かその上のどこかに `.git`（ディレクトリか、worktree のファイル）があるか
  static func containsGitWorkTree(_ directory: URL) -> Bool {
    var current = directory
    while true {
      let git = current.appending(path: ".git").path
      if (try? FileManager.default.attributesOfItem(atPath: git)) != nil {
        return true
      }
      let parent = current.deletingLastPathComponent()
      if parent.path == current.path {
        return false
      }
      current = parent
    }
  }
}

/// 書き出し先の誤り。パスは出さない（利用者が渡したものを、利用者に返すだけのため不要）
public enum OutputLocationError: Error, Hashable, Sendable {
  /// ファイル名がない（ディレクトリを指している）
  case notAFile
  case parentDirectoryMissing
  /// リポジトリ（git の作業ツリー）の中
  case insideRepository
  case alreadyExists
  case cannotWrite(code: Int32)

  public var message: String {
    switch self {
    case .notAFile: "--output にはファイルのパスを指定してください"
    case .parentDirectoryMissing: "--output の親ディレクトリがありません"
    case .insideRepository:
      "--output がリポジトリ（git の作業ツリー）の中です。結果は発話本文を含むため、リポジトリの外を指定してください"
    case .alreadyExists: "--output のファイルが既にあります。上書きしないため、別のパスを指定してください"
    case .cannotWrite(let code): "結果を書き出せません（エラーコード \(code)）"
    }
  }
}
