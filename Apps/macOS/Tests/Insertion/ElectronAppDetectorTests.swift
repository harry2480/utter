import Foundation
import Testing

@MainActor
struct ElectronAppDetectorTests {
  @Test("INS-01: 束の中に Electron Framework.framework があれば Electron 製とみなす")
  func detectsElectronFramework() {
    let detector = ElectronAppDetector(fileExists: {
      $0 == "/Applications/Editor.app/Contents/Frameworks/Electron Framework.framework"
    })

    #expect(detector.isElectron(bundleURL: URL(filePath: "/Applications/Editor.app")))
    #expect(!detector.isElectron(bundleURL: URL(filePath: "/Applications/Notes.app")))
  }

  @Test("INS-01: 束の場所が分からない・ファイルの URL でなければ Electron 製とみなさない")
  func unknownBundle() {
    let detector = ElectronAppDetector(fileExists: { _ in true })

    #expect(!detector.isElectron(bundleURL: nil))
    #expect(!detector.isElectron(bundleURL: URL(string: "https://example.com/Editor.app")))
  }

  @Test("INS-01: 同じ束の結果は覚えておき、ファイルを調べ直さない")
  func cachesResult() {
    var lookups = 0
    let detector = ElectronAppDetector(fileExists: { _ in
      lookups += 1
      return true
    })
    let url = URL(filePath: "/Applications/Editor.app")

    #expect(detector.isElectron(bundleURL: url))
    #expect(detector.isElectron(bundleURL: url))
    #expect(lookups == 1)
  }
}
