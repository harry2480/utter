import Foundation
import Testing

@testable import CloudRefinementEval

@Suite("出力先の検査と書き出し")
struct OutputLocationTests {
  @Test("リポジトリの外の、まだないファイルは受け付ける。検査ではファイルを作らない")
  func acceptsOutsideRepository() throws {
    let directory = try makeTemporaryDirectory()

    let destination = try OutputLocation.validate(
      "result.json", currentDirectory: directory.path, repositoryRoots: [])

    #expect(destination.path == directory.appending(path: "result.json").path)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
  }

  @Test("この道具のリポジトリの中は拒否する")
  func rejectsThisRepository() {
    let root = OutputLocation.buildRepositoryRoot
    #expect(FileManager.default.fileExists(atPath: root.appending(path: "Packages").path))
    for path in ["eval/result.json", "result.json", "Verification/CloudRefinementEval/out.json"] {
      #expect(throws: OutputLocationError.insideRepository) {
        try OutputLocation.validate(path, currentDirectory: root.path)
      }
    }
  }

  @Test("git の作業ツリー（.git がディレクトリでもファイルでも）の中は拒否する")
  func rejectsGitWorkTree() throws {
    for makesDirectory in [true, false] {
      let directory = try makeTemporaryDirectory()
      let git = directory.appending(path: ".git")
      if makesDirectory {
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: false)
      } else {
        try Data("gitdir: /elsewhere".utf8).write(to: git)
      }
      let nested = directory.appending(path: "a/b", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

      #expect(throws: OutputLocationError.insideRepository) {
        try OutputLocation.validate(
          "result.json", currentDirectory: nested.path, repositoryRoots: [])
      }
    }
  }

  @Test("リポジトリの中を指すシンボリックリンク・.. を解決して拒否し、大文字小文字の違いを同じとみなす")
  func resolvesPaths() throws {
    let directory = try makeTemporaryDirectory()
    let repository = try makeTemporaryDirectory()
    let link = directory.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repository)

    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.validate(
        "link/result.json", currentDirectory: directory.path, repositoryRoots: [repository])
    }
    // 大文字小文字の違いは、実在しないパスにならないよう比較の関数で確かめる（大文字小文字を区別するボリュームでも通るため）
    #expect(
      OutputLocation.isSame(
        URL(fileURLWithPath: repository.path.uppercased() + "/result.json"), orInside: repository))
    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.validate(
        "../\(repository.lastPathComponent)/result.json", currentDirectory: directory.path,
        repositoryRoots: [repository])
    }
  }

  @Test("既にあるファイル・リンク先のないシンボリックリンクは上書きしない")
  func rejectsExisting() throws {
    let directory = try makeTemporaryDirectory()
    try Data().write(to: directory.appending(path: "exists.json"))
    try FileManager.default.createSymbolicLink(
      atPath: directory.appending(path: "dangling.json").path, withDestinationPath: "/nonexistent")

    for name in ["exists.json", "dangling.json"] {
      #expect(throws: OutputLocationError.alreadyExists) {
        try OutputLocation.validate(name, currentDirectory: directory.path, repositoryRoots: [])
      }
    }
  }

  @Test("親ディレクトリがない・ディレクトリを指す")
  func rejectsInvalidPaths() throws {
    let directory = try makeTemporaryDirectory()
    #expect(throws: OutputLocationError.parentDirectoryMissing) {
      try OutputLocation.validate(
        "missing/result.json", currentDirectory: directory.path, repositoryRoots: [])
    }
    for path in ["out/", ".", ".."] {
      #expect(throws: OutputLocationError.notAFile) {
        try OutputLocation.validate(path, currentDirectory: directory.path, repositoryRoots: [])
      }
    }
  }

  @Test("検査の後に親ディレクトリがリポジトリの中へのリンクに置き換えられても、リポジトリの中には書かない")
  func rejectsParentReplacedAfterValidation() throws {
    let directory = try makeTemporaryDirectory()
    let repository = try makeTemporaryDirectory()
    let parent = directory.appending(path: "out", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
    let destination = try OutputLocation.validate(
      "out/result.json", currentDirectory: directory.path, repositoryRoots: [repository])

    try FileManager.default.removeItem(at: parent)
    try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: repository)

    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.publish(Data("[]".utf8), to: destination, repositoryRoots: [repository])
    }
    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.writeNew(Data("[]".utf8), to: destination, repositoryRoots: [repository])
    }
    #expect(try contents(of: repository) == [])
  }

  @Test("所有者だけが読み書きできるファイルとして新しく書き、既にあれば書かない")
  func writesOwnerOnlyFile() throws {
    let directory = try makeTemporaryDirectory()
    let destination = directory.appending(path: "result.json")

    try OutputLocation.writeNew(Data("[]".utf8), to: destination)

    #expect(try permissions(destination) == 0o600)
    #expect(try Data(contentsOf: destination) == Data("[]".utf8))
    #expect(throws: OutputLocationError.alreadyExists) {
      try OutputLocation.writeNew(Data("{}".utf8), to: destination)
    }
    #expect(try Data(contentsOf: destination) == Data("[]".utf8))
  }

  @Test("一時ファイルに書いてから名前を付け、一時ファイルを残さない。目的の名前が既にあれば上書きしない")
  func publishesViaTemporaryFile() throws {
    let directory = try makeTemporaryDirectory()
    let destination = directory.appending(path: "result.json")

    try OutputLocation.publish(Data("[1]".utf8), to: destination)

    #expect(try Data(contentsOf: destination) == Data("[1]".utf8))
    #expect(try permissions(destination) == 0o600)
    #expect(try contents(of: directory) == ["result.json"])

    #expect(throws: OutputLocationError.alreadyExists) {
      try OutputLocation.publish(Data("[2]".utf8), to: destination)
    }
    #expect(try Data(contentsOf: destination) == Data("[1]".utf8))
    #expect(try contents(of: directory) == ["result.json"])
  }

  @Test("書き出す直前に出力先を検査し直し、書けなければ結果を失わないよう別名に書く")
  func savesElsewhereWhenDestinationAppeared() throws {
    let directory = try makeTemporaryDirectory()
    // 送っている間に、目的の名前のファイルが作られた
    try Data("other".utf8).write(to: directory.appending(path: "result.json"))

    let result = try OutputLocation.writeResult(
      Data("[1]".utf8), path: "result.json", currentDirectory: directory.path, repositoryRoots: [])

    guard case .savedElsewhere(let partial, let reason) = result else {
      Issue.record("別名に書かれていない: \(result)")
      return
    }
    #expect(reason == .alreadyExists)
    #expect(partial.deletingLastPathComponent().path == directory.path)
    #expect(partial.lastPathComponent.hasPrefix("result.json.partial-"))
    #expect(try Data(contentsOf: partial) == Data("[1]".utf8))
    #expect(try permissions(partial) == 0o600)
    #expect(try Data(contentsOf: directory.appending(path: "result.json")) == Data("other".utf8))
  }

  @Test("出力先がリポジトリの中に変わっていたら、別名も中には書かず、一時ディレクトリに書く")
  func savesToTemporaryDirectoryWhenInsideRepository() throws {
    let directory = try makeTemporaryDirectory()
    let temporary = try makeTemporaryDirectory()

    let result = try OutputLocation.writeResult(
      Data("[1]".utf8), path: "result.json", currentDirectory: directory.path,
      repositoryRoots: [directory], temporaryDirectory: temporary)

    guard case .savedElsewhere(let partial, let reason) = result else {
      Issue.record("別名に書かれていない: \(result)")
      return
    }
    #expect(reason == .insideRepository)
    #expect(partial.deletingLastPathComponent().path == temporary.path)
    #expect(try Data(contentsOf: partial) == Data("[1]".utf8))
    #expect(try contents(of: directory).isEmpty)
  }

  @Test("出力先に書ければ目的の名前で書く")
  func writesResult() throws {
    let directory = try makeTemporaryDirectory()

    let result = try OutputLocation.writeResult(
      Data("[1]".utf8), path: "result.json", currentDirectory: directory.path, repositoryRoots: [])

    #expect(result == .written(directory.appending(path: "result.json")))
    #expect(try contents(of: directory) == ["result.json"])
  }

  private func permissions(_ url: URL) throws -> Int16? {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.int16Value
  }

  private func contents(of directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
  }
}
