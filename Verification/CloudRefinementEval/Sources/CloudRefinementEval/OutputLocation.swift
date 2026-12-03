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

  /// 検査済みの書き出し先に、結果を丸ごと書いてから名前を付ける。
  ///
  /// 同じディレクトリに所有者だけが読み書きできる一時ファイル（`O_EXCL | O_NOFOLLOW`、権限 600）を書き、
  /// 書き終えてから `linkat(2)` で目的の名前を付ける。目的の名前が既にあれば失敗し、上書きしない。
  /// 途中までのファイルを目的の名前で残さない。一時ファイルは成功しても失敗しても消す。
  /// 親ディレクトリは開いた記述子で固定し、検査の後に置き換えられても、その記述子を基準に作る（`openParent`）。
  public static func publish(
    _ data: Data, to destination: URL, repositoryRoots: [URL] = [buildRepositoryRoot]
  ) throws(OutputLocationError) {
    let parent = try openParent(of: destination, repositoryRoots: repositoryRoots)
    defer { close(parent) }
    let temporary = ".\(destination.lastPathComponent).tmp-\(UUID().uuidString)"
    try writeNew(data, in: parent, name: temporary)
    defer { unlinkat(parent, temporary, 0) }
    guard linkat(parent, temporary, parent, destination.lastPathComponent, 0) == 0 else {
      throw errno == EEXIST ? .alreadyExists : .cannotWrite(code: errno)
    }
  }

  /// 所有者だけが読み書きできる新しいファイルとして書く（`O_EXCL | O_NOFOLLOW`、権限 600）。
  ///
  /// 既にある（検査の後に作られた）ファイルやシンボリックリンクには書かない。書き込みに失敗したら、作ったファイルを消す。
  /// 親ディレクトリは開いた記述子で固定する（`openParent`）。
  public static func writeNew(
    _ data: Data, to destination: URL, repositoryRoots: [URL] = [buildRepositoryRoot]
  ) throws(OutputLocationError) {
    let parent = try openParent(of: destination, repositoryRoots: repositoryRoots)
    defer { close(parent) }
    try writeNew(data, in: parent, name: destination.lastPathComponent)
  }

  /// 書き出し先の親ディレクトリを開き、開いたディレクトリの実際の場所がリポジトリの外かを検査し直す。
  ///
  /// `validate` の後に親（やその上）がリポジトリの中へのシンボリックリンクに置き換えられても、
  /// 開いた記述子が指す場所で判定する。以後の作成・名前付け・削除はこの記述子を基準に行う（`openat` など）ため、
  /// 検査した後にパスが置き換えられても、検査したディレクトリの外には書かない。
  /// - Returns: 親ディレクトリの記述子。呼び出し側で `close` する
  static func openParent(
    of destination: URL, repositoryRoots: [URL]
  ) throws(OutputLocationError) -> Int32 {
    let descriptor = open(
      destination.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard descriptor >= 0 else {
      throw errno == ENOENT || errno == ENOTDIR
        ? .parentDirectoryMissing : .cannotWrite(code: errno)
    }
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else {
      let code = errno
      close(descriptor)
      throw .cannotWrite(code: code)
    }
    let opened = URL(
      fileURLWithPath: String(
        decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self),
      isDirectory: true
    ).standardizedFileURL
    let insideRepository =
      repositoryRoots.contains {
        isSame(opened, orInside: $0.resolvingSymlinksInPath().standardizedFileURL)
      }
      || containsGitWorkTree(opened)
    guard !insideRepository else {
      close(descriptor)
      throw .insideRepository
    }
    return descriptor
  }

  /// 開いた親ディレクトリの中に、所有者だけが読み書きできる新しいファイルとして書く
  private static func writeNew(
    _ data: Data, in parent: Int32, name: String
  ) throws(OutputLocationError) {
    let descriptor = openat(
      parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else {
      throw errno == EEXIST ? .alreadyExists : .cannotWrite(code: errno)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: data)
      try handle.close()
    } catch {
      unlinkat(parent, name, 0)
      throw .cannotWrite(code: Int32((error as NSError).code))
    }
  }

  /// 送信後に結果を書き出す。送った結果を失わないよう、書き出す直前に出力先を検査し直す。
  ///
  /// 目的の名前で書けなければ、同じディレクトリの別名（`<出力先>.partial-<UUID>`）に書く。
  /// その別名もリポジトリの中などで書けなければ、一時ディレクトリ（リポジトリの外）に書く。
  /// - Returns: 書いた場所。目的の名前で書けなかったときは、その理由と別名の場所
  /// - Throws: どこにも書けなかった場合
  public static func writeResult(
    _ data: Data,
    path: String,
    currentDirectory: String,
    repositoryRoots: [URL],
    temporaryDirectory: URL = FileManager.default.temporaryDirectory
  ) throws(OutputLocationError) -> WriteResult {
    let failure: OutputLocationError
    do throws(OutputLocationError) {
      let destination = try validate(
        path, currentDirectory: currentDirectory, repositoryRoots: repositoryRoots)
      try publish(data, to: destination, repositoryRoots: repositoryRoots)
      return .written(destination)
    } catch {
      failure = error
    }
    let suffix = ".partial-\(UUID().uuidString)"
    var candidates = [path + suffix]
    candidates.append(
      temporaryDirectory.appending(
        path: "cloud-refinement-eval\(suffix).json", directoryHint: .notDirectory
      ).path)
    var lastError = failure
    for candidate in candidates {
      do throws(OutputLocationError) {
        let partial = try validate(
          candidate, currentDirectory: currentDirectory, repositoryRoots: repositoryRoots)
        try writeNew(data, to: partial, repositoryRoots: repositoryRoots)
        return .savedElsewhere(partial, reason: failure)
      } catch {
        lastError = error
      }
    }
    throw lastError
  }

  /// 結果を書いた場所
  public enum WriteResult: Hashable, Sendable {
    /// 目的の名前で書いた
    case written(URL)
    /// 目的の名前で書けず（`reason`）、結果を失わないよう別名で書いた
    case savedElsewhere(URL, reason: OutputLocationError)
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
