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

  // MARK: - AX ツリーの公開を促す（#471）

  /// 促した回数・待った回数と、促した後に入力欄を公開するかを持つ
  private final class TreeRequests {
    var requested: [String] = []
    var pauses = 0
    var allowsRequest = true
    /// 何回目の待ちの後に公開するか（`nil` なら公開しない）
    var exposesAfterPauses: Int? = 1

    var isExposed: Bool {
      guard let exposesAfterPauses else { return false }
      return !requested.isEmpty && pauses >= exposesAfterPauses
    }
  }

  private func treeLookup(
    _ requests: TreeRequests, frontmostCode: Int32 = -25212, applicationLevelApps: Set<String> = []
  ) -> FocusedElementLookup<Element> {
    FocusedElementLookup(
      systemFocusedElement: { requests.isExposed ? .found(field) : .failed(code: -25212) },
      systemFocusedApplication: { .failed(code: -25212) },
      frontmostApplication: { frontmost },
      focusedElement: { _ in
        frontmostCode == -25212 ? .failed(code: -25212) : .failed(code: frontmostCode)
      },
      isApplicationLevelAllowed: { applicationLevelApps.contains($0.name) },
      isSameApplication: { $0.name == $1.name },
      requestTree: { app in
        guard requests.allowsRequest else { return false }
        requests.requested.append(app.name)
        return true
      },
      pause: { requests.pauses += 1 })
  }

  @Test("#471: 入力欄を取れないアプリには AX ツリーの公開を促し、待って探し直す")
  func requestsTreeAndRetries() throws {
    let requests = TreeRequests()
    var codes: [Int32] = []
    let result = try #require(treeLookup(requests).resolveRequestingTree(failureCodes: &codes))

    #expect(result.element == field)
    #expect(result.route == .systemWide)
    #expect(codes.isEmpty)
    #expect(requests.requested == ["frontmost"])
    #expect(requests.pauses == 1)
  }

  @Test("#471: Electron 製でアプリの要素しか取れないときも促し、入力欄が取れればそちらを使う")
  func requestsTreeInsteadOfApplicationLevel() throws {
    let requests = TreeRequests()
    requests.exposesAfterPauses = 2
    var codes: [Int32] = []
    let result = try #require(
      treeLookup(requests, applicationLevelApps: ["frontmost"])
        .resolveRequestingTree(failureCodes: &codes))

    #expect(result.route == .systemWide)
    #expect(requests.pauses == 2)
  }

  @Test("#471: 探し直しても取れなければ、決まった回数だけ待って最初の結果を返す")
  func retryLimit() {
    let requests = TreeRequests()
    requests.exposesAfterPauses = nil
    var codes: [Int32] = []
    #expect(treeLookup(requests).resolveRequestingTree(failureCodes: &codes) == nil)
    #expect(requests.pauses == FocusedElementLookup<Element>.treeRetryLimit)
    #expect(codes == [-25212, -25212, -25212])

    // Electron 製なら、アプリの要素そのものに戻る
    let electron = TreeRequests()
    electron.exposesAfterPauses = nil
    var electronCodes: [Int32] = []
    let result = treeLookup(electron, applicationLevelApps: ["frontmost"])
      .resolveRequestingTree(failureCodes: &electronCodes)
    #expect(result?.route == .applicationLevel)
  }

  @Test("#471: 同じアプリで促し済み（requestTree が false）なら待たない")
  func doesNotWaitTwice() {
    let requests = TreeRequests()
    requests.allowsRequest = false
    var codes: [Int32] = []
    #expect(treeLookup(requests).resolveRequestingTree(failureCodes: &codes) == nil)
    #expect(requests.pauses == 0)
  }

  @Test("#471: 促し済みで待たないときも、問い合わせの間に入力欄が取れるようになっていれば、待たずに探し直した結果を使う")
  func reResolvesWithoutWaitingWhenAlreadyRequested() throws {
    var lookups = 0
    var requested = 0
    let lookup = FocusedElementLookup<Element>(
      systemFocusedElement: {
        lookups += 1
        // 1回目（促す前）は取れず、促した後の探し直しで取れる
        return lookups > 1 ? .found(field) : .failed(code: -25212)
      },
      systemFocusedApplication: { .failed(code: -25212) },
      frontmostApplication: { frontmost },
      focusedElement: { _ in .failed(code: -25212) },
      isApplicationLevelAllowed: { $0.name == "frontmost" },
      isSameApplication: { $0.name == $1.name },
      requestTree: { _ in
        requested += 1
        return false
      },
      pause: { Issue.record("待たない") })
    var codes: [Int32] = []
    let result = try #require(lookup.resolveRequestingTree(failureCodes: &codes))
    #expect(result.route == .systemWide)
    #expect(result.element == field)
    #expect(requested == 1)
    #expect(lookups == 2)
  }

  @Test("#471: 入力欄を取れたとき・アプリが応答しないときは促さない")
  func doesNotRequestWhenFoundOrUnresponsive() throws {
    let found = TreeRequests()
    let foundLookup = FocusedElementLookup<Element>(
      systemFocusedElement: { .found(field) },
      systemFocusedApplication: { .failed(code: -25212) },
      frontmostApplication: { frontmost },
      focusedElement: { _ in .failed(code: -25212) },
      requestTree: {
        found.requested.append($0.name)
        return true
      },
      pause: { found.pauses += 1 })
    var codes: [Int32] = []
    #expect(foundLookup.resolveRequestingTree(failureCodes: &codes)?.route == .systemWide)
    #expect(found.requested.isEmpty)

    let unresponsive = TreeRequests()
    var unresponsiveCodes: [Int32] = []
    #expect(
      treeLookup(unresponsive, frontmostCode: cannotComplete)
        .resolveRequestingTree(failureCodes: &unresponsiveCodes) == nil)
    #expect(unresponsive.requested.isEmpty)
    #expect(unresponsive.pauses == 0)
  }

  @Test("#471: フォーカス中のアプリが最前面のアプリと違うときは、フォーカス中のアプリ（キー入力の向かう先）に促す")
  func requestsFocusedApplication() throws {
    let requests = TreeRequests()
    let lookup = FocusedElementLookup<Element>(
      systemFocusedElement: { requests.isExposed ? .found(field) : .failed(code: -25212) },
      systemFocusedApplication: { .found(app) },
      frontmostApplication: { frontmost },
      focusedElement: { _ in .failed(code: -25212) },
      isSameApplication: { $0.name == $1.name },
      requestTree: {
        requests.requested.append($0.name)
        return true
      },
      pause: { requests.pauses += 1 })
    var codes: [Int32] = []
    #expect(lookup.resolveRequestingTree(failureCodes: &codes)?.route == .systemWide)
    #expect(requests.requested == ["app"])
  }

  @Test("#471: 最前面のアプリが取れなくても、フォーカス中のアプリが公開していなければ促す")
  func requestsWithoutFrontmost() {
    let requests = TreeRequests()
    let lookup = FocusedElementLookup<Element>(
      systemFocusedElement: { requests.isExposed ? .found(field) : .failed(code: -25212) },
      systemFocusedApplication: { .found(app) },
      frontmostApplication: { nil },
      focusedElement: { _ in .failed(code: -25212) },
      requestTree: {
        requests.requested.append($0.name)
        return true
      },
      pause: { requests.pauses += 1 })
    var codes: [Int32] = []
    #expect(lookup.resolveRequestingTree(failureCodes: &codes)?.route == .systemWide)
    #expect(requests.requested == ["app"])
  }

  @Test("#471: 待つ間に入力先のアプリが替わったら、待つ前の結果ではなく最後に探し直した結果を返す")
  func returnsLatestWhenTargetChanged() {
    let requests = TreeRequests()
    requests.exposesAfterPauses = nil
    let other = Element(name: "other")
    var current = "frontmost"
    let lookup = FocusedElementLookup<Element>(
      systemFocusedElement: { .failed(code: -25212) },
      systemFocusedApplication: { .failed(code: -25212) },
      frontmostApplication: { current == "frontmost" ? frontmost : other },
      focusedElement: { _ in .failed(code: -25212) },
      isApplicationLevelAllowed: { $0.name == "frontmost" },
      isSameApplication: { $0.name == $1.name },
      requestTree: {
        requests.requested.append($0.name)
        return true
      },
      pause: {
        requests.pauses += 1
        current = "other"
      })
    var codes: [Int32] = []
    // 待つ前は frontmost のアプリの要素だったが、替わった先（other）は Electron 製でないため取れない
    #expect(lookup.resolveRequestingTree(failureCodes: &codes) == nil)
    #expect(requests.pauses == FocusedElementLookup<Element>.treeRetryLimit)
  }
}
