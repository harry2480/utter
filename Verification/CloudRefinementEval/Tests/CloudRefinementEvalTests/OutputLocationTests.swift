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

  @Test("リポジトリの中を指すシンボリックリンク・大文字小文字の違い・.. を解決して拒否する")
  func resolvesPaths() throws {
    let directory = try makeTemporaryDirectory()
    let repository = try makeTemporaryDirectory()
    let link = directory.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repository)

    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.validate(
        "link/result.json", currentDirectory: directory.path, repositoryRoots: [repository])
    }
    #expect(throws: OutputLocationError.insideRepository) {
      try OutputLocation.validate(
        repository.path.uppercased() + "/result.json", currentDirectory: "/",
        repositoryRoots: [repository])
    }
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

  @Test("所有者だけが読み書きできるファイルとして新しく書き、既にあれば書かない")
  func writesOwnerOnlyFile() throws {
    let directory = try makeTemporaryDirectory()
    let destination = directory.appending(path: "result.json")

    try OutputLocation.write(Data("[]".utf8), to: destination)

    let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.int16Value == 0o600)
    #expect(try Data(contentsOf: destination) == Data("[]".utf8))
    #expect(throws: OutputLocationError.alreadyExists) {
      try OutputLocation.write(Data("{}".utf8), to: destination)
    }
    #expect(try Data(contentsOf: destination) == Data("[]".utf8))
  }
}
