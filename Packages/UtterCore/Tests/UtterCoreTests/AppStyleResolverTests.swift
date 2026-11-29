import Testing

@testable import UtterCore

struct AppStyleResolverTests {
  @Test(
    "CTX-01: 既定の対応表で前面アプリからスタイルを選ぶ",
    arguments: [
      ("com.hnc.Discord", RefinementStyle.concise),
      ("com.tinyspeck.slackmacgap", .concise),
      ("com.apple.mail", .polite),
      ("com.apple.dt.Xcode", .technical),
      ("com.microsoft.VSCode", .technical),
      ("com.todesktop.230313mzl4w4u92", .technical),
      ("com.apple.Terminal", .command),
      ("com.googlecode.iterm2", .command),
      ("com.apple.iWork.Pages", .document),
      ("com.microsoft.Word", .document),
    ])
  func resolvesBuiltInStyles(_ bundleID: String, _ expected: RefinementStyle) {
    #expect(AppStyleResolver().style(forBundleID: bundleID) == expected)
  }

  @Test(
    "CTX-01: 未知のアプリ・前面アプリ不明は standard",
    arguments: ["com.example.unknown", "", nil] as [String?])
  func unknownAppIsStandard(_ bundleID: String?) {
    #expect(AppStyleResolver().style(forBundleID: bundleID) == .standard)
  }

  @Test("CTX-01: bundle ID は大文字・小文字を区別せずに照合する")
  func matchesCaseInsensitively() {
    let resolver = AppStyleResolver()

    #expect(resolver.style(forBundleID: "COM.APPLE.TERMINAL") == .command)
    #expect(resolver.style(forBundleID: "com.hnc.discord") == .concise)
  }

  @Test("CTX-01: 既定の対応表は standard 以外のすべての区分を含む")
  func builtInTableCoversAllStyles() {
    let styles = Set(AppStyleResolver.builtInGroups.map(\.style))

    #expect(styles == Set(RefinementStyle.allCases).subtracting([.standard]))
  }

  @Test("CTX-01, #315: 区分ごとに識別子があり、すべての区分が既定の対応表に1度ずつ現れる")
  func everyGroupHasStableIdentifier() {
    let groups = AppStyleResolver.builtInGroups.map(\.group)
    #expect(groups == AppStyleGroup.allCases)
    #expect(
      AppStyleGroup.allCases.map(\.rawValue) == ["chat", "mail", "code", "terminal", "document"])
  }

  @Test("#315: 無効にした区分のアプリは standard、ほかの区分と既定の対応表は変えない")
  func disabledGroupIsStandard() {
    let resolver = AppStyleResolver(disabledGroups: [.chat, .terminal])
    #expect(resolver.style(forBundleID: "com.tinyspeck.slackmacgap") == .standard)
    #expect(resolver.style(forBundleID: "COM.APPLE.TERMINAL") == .standard)
    #expect(resolver.style(forBundleID: "com.apple.mail") == .polite)
    #expect(resolver.style(forBundleID: "com.apple.dt.Xcode") == .technical)
    #expect(resolver.defaultStyles == AppStyleResolver().defaultStyles)
  }

  @Test("#315: アプリ別の上書きは区分の無効より優先する")
  func overrideBeatsDisabledGroup() {
    var resolver = AppStyleResolver(disabledGroups: [.chat])
    resolver.setOverride(.polite, forBundleID: "com.tinyspeck.slackmacgap")
    #expect(resolver.style(forBundleID: "com.tinyspeck.slackmacgap") == .polite)
    #expect(resolver.style(forBundleID: "com.hnc.Discord") == .standard)
  }

  @Test("#315: 区分を無効にしなければ既定のとおり")
  func noDisabledGroupsKeepsDefaults() {
    let resolver = AppStyleResolver(disabledGroups: [])
    for group in AppStyleResolver.builtInGroups {
      for bundleID in group.bundleIDs {
        #expect(resolver.style(forBundleID: bundleID) == group.style)
      }
    }
  }

  @Test("CTX-01: 既定の対応表に bundle ID の重複がない")
  func builtInTableHasNoDuplicates() {
    let allIDs = AppStyleResolver.builtInGroups.flatMap(\.bundleIDs).map { $0.lowercased() }

    #expect(Set(allIDs).count == allIDs.count)
  }

  @Test("CTX-02: 利用者のアプリ別上書きは既定の対応表より優先される", arguments: RefinementStyle.allCases)
  func overrideTakesPrecedence(_ style: RefinementStyle) {
    var resolver = AppStyleResolver()
    resolver.setOverride(style, forBundleID: "com.apple.Terminal")

    #expect(resolver.style(forBundleID: "com.apple.Terminal") == style)
  }

  @Test("CTX-02: 未知のアプリにも上書きを設定できる")
  func overrideUnknownApp() {
    let resolver = AppStyleResolver(overrides: ["com.example.Notes": .document])

    #expect(resolver.style(forBundleID: "com.example.notes") == .document)
    #expect(resolver.style(forBundleID: "com.example.other") == .standard)
  }

  @Test("CTX-02: 上書きを外すと既定の対応表に戻る")
  func removingOverrideRestoresDefault() {
    var resolver = AppStyleResolver(overrides: ["com.hnc.Discord": .polite])
    #expect(resolver.style(forBundleID: "com.hnc.Discord") == .polite)

    resolver.setOverride(nil, forBundleID: "COM.HNC.DISCORD")

    #expect(resolver.overrides.isEmpty)
    #expect(resolver.style(forBundleID: "com.hnc.Discord") == .concise)
  }

  @Test("CTX-02: 上書きは大文字・小文字を区別せず、最後に設定した値が使われる")
  func overrideIsCaseInsensitive() {
    var resolver = AppStyleResolver()
    resolver.setOverride(.polite, forBundleID: "com.apple.terminal")
    resolver.setOverride(.document, forBundleID: "COM.APPLE.TERMINAL")

    #expect(resolver.overrides == ["com.apple.terminal": .document])
    #expect(resolver.style(forBundleID: "com.apple.Terminal") == .document)
  }

  @Test("CTX-01 / CTX-02: 大文字・小文字だけが異なる初期値は Unicode スカラー順で先のキーを採る")
  func duplicateKeysAreResolvedDeterministically() {
    // 大文字は小文字より Unicode スカラー値が小さいため、"COM.EXAMPLE.APP" の値が採られる。
    let keys: [String: RefinementStyle] = ["com.example.app": .polite, "COM.EXAMPLE.APP": .command]
    let fromDefaults = AppStyleResolver(defaultStyles: keys)
    let fromOverrides = AppStyleResolver(defaultStyles: [:], overrides: keys)

    #expect(fromDefaults.style(forBundleID: "com.example.app") == .command)
    #expect(fromOverrides.style(forBundleID: "com.example.app") == .command)
  }

  @Test("CTX-02: 空文字の bundle ID には上書きを設定しない")
  func ignoresEmptyBundleIDOverride() {
    var resolver = AppStyleResolver(overrides: ["": .polite])
    resolver.setOverride(.command, forBundleID: "")

    #expect(resolver.overrides.isEmpty)
    #expect(resolver.style(forBundleID: "") == .standard)
  }

  @Test("CTX-01: 既定の対応表を差し替えられる")
  func customDefaultStyles() {
    let resolver = AppStyleResolver(defaultStyles: ["com.example.Chat": .concise])

    #expect(resolver.style(forBundleID: "com.example.chat") == .concise)
    #expect(resolver.style(forBundleID: "com.apple.Terminal") == .standard)
  }
}
