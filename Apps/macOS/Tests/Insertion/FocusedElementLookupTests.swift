import Testing

struct FocusedElementLookupTests {
  /// AX の要素の代わり
  private struct Element: Equatable {
    let name: String
  }

  private let field = Element(name: "field")
  private let app = Element(name: "app")
  private let frontmost = Element(name: "frontmost")
  private let cannotComplete: Int32 = -25204

  private func lookup(
    system: FocusedElementLookup<Element>.Query,
    focusedApplication: FocusedElementLookup<Element>.Query,
    frontmost: Element?,
    focusedElements: [String: FocusedElementLookup<Element>.Query] = [:],
    applicationLevelApps: Set<String> = []
  ) -> FocusedElementLookup<Element> {
    FocusedElementLookup(
      systemFocusedElement: { system },
      systemFocusedApplication: { focusedApplication },
      frontmostApplication: { frontmost },
      focusedElement: { focusedElements[$0.name] ?? .failed(code: -25212) },
      isApplicationLevelAllowed: { applicationLevelApps.contains($0.name) },
      isSameApplication: { $0.name == $1.name })
  }

  @Test("INS-01: システム全体から入力欄を取れれば、それを使う")
  func systemWide() throws {
    let result = try #require(
      lookup(system: .found(field), focusedApplication: .found(app), frontmost: frontmost)
        .resolve())

    #expect(result.element == field)
    #expect(result.route == .systemWide)
    #expect(result.failureCodes.isEmpty)
  }

  @Test("INS-01: システム全体の入力欄が取れなければ、フォーカス中のアプリから取る")
  func systemWideFocusedApplication() throws {
    let result = try #require(
      lookup(
        system: .failed(code: -25212), focusedApplication: .found(app), frontmost: frontmost,
        focusedElements: ["app": .found(field)]
      ).resolve())

    #expect(result.element == field)
    #expect(result.route == .systemWideFocusedApplication)
  }

  @Test("INS-01, #239: macOS 27 でシステム全体への問い合わせが -25204 で失敗したら、最前面のアプリから取る")
  func frontmostFallback() throws {
    let result = try #require(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: frontmost, focusedElements: ["frontmost": .found(field)]
      ).resolve())

    #expect(result.element == field)
    #expect(result.route == .frontmostApplication)
    #expect(result.failureCodes == [cannotComplete, cannotComplete])
  }

  @Test("INS-01: フォーカス中のアプリから取れなくても、最前面のアプリから取る")
  func focusedApplicationWithoutElement() throws {
    let result = try #require(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .found(app),
        frontmost: frontmost,
        focusedElements: ["app": .failed(code: cannotComplete), "frontmost": .found(field)]
      ).resolve())

    #expect(result.route == .frontmostApplication)
    #expect(result.failureCodes == [cannotComplete, cannotComplete])
  }

  @Test("INS-01: どの経路でも取れなければ nil（挿入先がないとして扱う）")
  func notFound() {
    #expect(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: nil
      ).resolve() == nil)
    #expect(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: frontmost, focusedElements: ["frontmost": .failed(code: -25212)]
      ).resolve() == nil)
  }

  @Test("INS-01, 7章: 入力欄が取れず、最前面のアプリが Electron 製なら、アプリの要素そのものを使う")
  func applicationLevelForElectron() throws {
    let noValue: Int32 = -25212
    var codes: [Int32] = []
    let result = try #require(
      lookup(
        system: .failed(code: noValue), focusedApplication: .failed(code: noValue),
        frontmost: frontmost, applicationLevelApps: ["frontmost"]
      ).resolve(failureCodes: &codes))

    #expect(result.element == frontmost)
    #expect(result.route == .applicationLevel)
    #expect(result.failureCodes == [noValue, noValue, noValue])
    #expect(codes == [noValue, noValue, noValue])
  }

  @Test("INS-01, 7章: フォーカス中のアプリが取れれば、最前面のアプリでなくそちらをアプリの要素として使う")
  func applicationLevelPrefersFocusedApplication() throws {
    var codes: [Int32] = []
    let result = try #require(
      lookup(
        system: .failed(code: -25212), focusedApplication: .found(app), frontmost: frontmost,
        applicationLevelApps: ["app", "frontmost"]
      ).resolve(failureCodes: &codes))

    #expect(result.element == app)
    #expect(result.route == .applicationLevel)
    #expect(codes == [-25212, -25212, -25212])
  }

  @Test("7章: フォーカス中のアプリが Electron 製でなければ、最前面のアプリが Electron 製でもアプリの要素は使わない")
  func noApplicationLevelWhenFocusedApplicationIsNotElectron() {
    #expect(
      lookup(
        system: .failed(code: -25212), focusedApplication: .found(app), frontmost: frontmost,
        applicationLevelApps: ["frontmost"]
      ).resolve() == nil)
  }

  @Test("INS-01: 応答しない（-25212 以外で失敗した）アプリには、アプリの要素を使わない")
  func noApplicationLevelForUnresponsiveApp() {
    #expect(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: frontmost, focusedElements: ["frontmost": .failed(code: cannotComplete)],
        applicationLevelApps: ["frontmost"]
      ).resolve() == nil)
  }

  @Test("INS-01, 7章, #239: システム全体への問い合わせが -25204 で失敗しても、Electron 製のアプリ自身が -25212 を返せばアプリの要素を使う")
  func applicationLevelWhenSystemWideCannotComplete() throws {
    var codes: [Int32] = []
    let result = try #require(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: frontmost, focusedElements: ["frontmost": .failed(code: -25212)],
        applicationLevelApps: ["frontmost"]
      ).resolve(failureCodes: &codes))

    #expect(result.element == frontmost)
    #expect(result.route == .applicationLevel)
    #expect(codes == [cannotComplete, cannotComplete, -25212])
  }

  @Test("INS-01: フォーカス中のアプリが応答しなければ、最前面のアプリが -25212 を返してもアプリの要素は使わない")
  func noApplicationLevelWhenFocusedApplicationIsUnresponsive() {
    #expect(
      lookup(
        system: .failed(code: -25212), focusedApplication: .found(app), frontmost: frontmost,
        focusedElements: [
          "app": .failed(code: cannotComplete), "frontmost": .failed(code: -25212),
        ],
        applicationLevelApps: ["app", "frontmost"]
      ).resolve() == nil)
  }

  @Test("INS-01: フォーカス中のアプリと最前面のアプリが同じで、2回目の問い合わせが -25212 以外で失敗したら、アプリの要素は使わない")
  func noApplicationLevelWhenSameApplicationFailsLater() {
    var queries = 0
    let lookup = FocusedElementLookup<Element>(
      systemFocusedElement: { .failed(code: -25212) },
      systemFocusedApplication: { .found(app) },
      frontmostApplication: { app },
      focusedElement: { _ in
        queries += 1
        return .failed(code: queries == 1 ? -25212 : cannotComplete)
      },
      isApplicationLevelAllowed: { _ in true },
      isSameApplication: { $0.name == $1.name })

    #expect(lookup.resolve() == nil)
  }

  @Test("INS-01: フォーカス中のアプリと最前面のアプリが同じで、どちらの問い合わせも -25212 なら、アプリの要素を使う")
  func applicationLevelWhenSameApplicationReturnsNoValueTwice() throws {
    let result = try #require(
      lookup(
        system: .failed(code: -25212), focusedApplication: .found(app), frontmost: app,
        applicationLevelApps: ["app"]
      ).resolve())

    #expect(result.element == app)
    #expect(result.route == .applicationLevel)
  }

  @Test("INS-01: 最前面のアプリから入力欄が取れれば、Electron 製でもアプリの要素は使わない")
  func fieldPreferredOverApplicationLevel() throws {
    let result = try #require(
      lookup(
        system: .failed(code: -25212), focusedApplication: .failed(code: -25212),
        frontmost: frontmost, focusedElements: ["frontmost": .found(field)],
        applicationLevelApps: ["frontmost"]
      ).resolve())

    #expect(result.element == field)
    #expect(result.route == .frontmostApplication)
  }

  @Test("INS-01: Electron 製でないアプリでは、入力欄が取れなければ nil のまま（判定できない側, 7章）")
  func noApplicationLevelForOtherApps() {
    var codes: [Int32] = []
    #expect(
      lookup(
        system: .failed(code: -25212), focusedApplication: .failed(code: -25212),
        frontmost: frontmost
      ).resolve(failureCodes: &codes) == nil)
    #expect(codes == [-25212, -25212, -25212])
  }

  @Test("INS-01: 最前面のアプリが取れなければ、失敗のコードに -1 を足す")
  func missingFrontmostCode() {
    var codes: [Int32] = []
    #expect(
      lookup(
        system: .failed(code: cannotComplete), focusedApplication: .failed(code: cannotComplete),
        frontmost: nil
      ).resolve(failureCodes: &codes) == nil)
    #expect(codes == [cannotComplete, cannotComplete, -1])
  }
}
