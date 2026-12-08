import Testing

@testable import UtterCore

struct ConsentScreenStateTests {
  @Test("AC-06: 既定はすべて未同意で、送信する機能がある対象（Claude への整形）の行を表示する")
  func defaultsToNotGranted() {
    let screen = ConsentScreenState()

    #expect(screen.rows.map(\.scope) == [.transmission(.textRefinement(.claude))])
    #expect(screen.rows.allSatisfy { $0.status == .notGranted && !$0.isGranted })
    #expect(screen.rows.allSatisfy { $0.statusLabel == "未同意" })
    #expect(CloudTransmission.allCases.allSatisfy { !screen.consent.allows($0) })
  }

  @Test("AC-06: 行ごとに同意すると、その対象だけが同意済みになる")
  func grantsOnlyTheScope() {
    var screen = ConsentScreenState()

    screen.setGranted(true, for: .transmission(.textRefinement(.claude)))

    #expect(screen.consent.allows(.textRefinement(.claude)))
    #expect(!screen.consent.allows(.textRefinement(.chatGPT)))
    #expect(!screen.consent.isGranted(.crossProviderFallback))
    #expect(screen.rows.map(\.statusLabel) == ["同意済み"])
  }

  @Test("AC-06: 撤回すると次の判定から送信不可になり、撤回済みと表示する")
  func revokeTakesEffectImmediately() {
    var screen = ConsentScreenState()
    screen.setGranted(true, for: .transmission(.textRefinement(.claude)))

    screen.setGranted(false, for: .transmission(.textRefinement(.claude)))

    #expect(!screen.consent.allows(.textRefinement(.claude)))
    #expect(screen.rows[0].status == .revoked)
    #expect(screen.rows[0].statusLabel == "撤回済み")
    #expect(!screen.rows[0].isGranted)
  }

  @Test("AC-06: 同意していない対象の撤回は未同意のまま")
  func revokingNotGrantedKeepsNotGranted() {
    var screen = ConsentScreenState()

    screen.setGranted(false, for: .crossProviderFallback)

    #expect(screen.consent == ConsentState())
  }

  @Test("AI-04: 自動切り替えへの同意だけでは切り替えず、両方の整形の同意が要る")
  func fallbackNeedsBothDestinations() {
    var screen = ConsentScreenState()
    screen.setGranted(true, for: .crossProviderFallback)
    screen.setGranted(true, for: .transmission(.textRefinement(.claude)))
    #expect(!screen.consent.allowsFallback(from: .claude, to: .chatGPT))

    screen.setGranted(true, for: .transmission(.textRefinement(.chatGPT)))
    #expect(screen.consent.allowsFallback(from: .claude, to: .chatGPT))

    screen.setGranted(false, for: .transmission(.textRefinement(.chatGPT)))
    #expect(!screen.consent.allowsFallback(from: .claude, to: .chatGPT))
  }

  @Test("AC-06, AC-14: Edit Mode のある画面では、選択テキストの送信の行を整形の行とは別に表示する")
  func editModeScopesAreShownSeparately() {
    var screen = ConsentScreenState(additionalScopes: ConsentScreenState.editModeScopes)

    #expect(
      screen.rows.map(\.scope) == [
        .transmission(.textRefinement(.claude)), .transmission(.editSelection(.claude)),
      ])
    #expect(screen.rows.allSatisfy { $0.status == .notGranted })

    screen.setGranted(true, for: .transmission(.editSelection(.claude)))
    #expect(screen.consent.allows(.editSelection(.claude)))
    #expect(!screen.consent.allows(.textRefinement(.claude)))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "同意済み"])

    screen.setGranted(false, for: .transmission(.editSelection(.claude)))
    #expect(!screen.consent.allows(.editSelection(.claude)))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "撤回済み"])
  }

  @Test("AC-06, #50: ChatGPT への整形のある画面では、ChatGPT への送信の行を Claude の行とは別に表示し、個別に同意できる")
  func chatGPTRefinementScopesAreShownSeparately() {
    var screen = ConsentScreenState(
      additionalScopes: ConsentScreenState.chatGPTRefinementScopes
        + ConsentScreenState.editModeScopes)

    #expect(
      screen.rows.map(\.scope) == [
        .transmission(.textRefinement(.claude)), .transmission(.textRefinement(.chatGPT)),
        .transmission(.editSelection(.claude)),
      ])

    screen.setGranted(true, for: .transmission(.textRefinement(.chatGPT)))
    #expect(screen.consent.allows(.textRefinement(.chatGPT)))
    #expect(!screen.consent.allows(.textRefinement(.claude)))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "同意済み", "未同意"])

    // macOS の同意の画面の構成にも ChatGPT への整形の行がある
    #expect(
      ConsentScreenState(additionalScopes: ConsentScreenState.macOSScopes).rows.map(\.scope)
        .contains(.transmission(.textRefinement(.chatGPT))))

    screen.setGranted(false, for: .transmission(.textRefinement(.chatGPT)))
    #expect(!screen.consent.allows(.textRefinement(.chatGPT)))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "撤回済み", "未同意"])
  }

  @Test("AC-06, #188: クラウド STT のある画面では、音声の送信の行を整形・選択テキストの行とは別に表示する")
  func cloudSpeechRecognitionScopesAreShownSeparately() {
    var screen = ConsentScreenState(
      additionalScopes: ConsentScreenState.editModeScopes
        + ConsentScreenState.cloudSpeechRecognitionScopes)

    #expect(
      screen.rows.map(\.scope) == [
        .transmission(.textRefinement(.claude)), .transmission(.editSelection(.claude)),
        .transmission(.speechRecognition),
      ])

    screen.setGranted(true, for: .transmission(.speechRecognition))
    #expect(screen.consent.allows(.speechRecognition))
    #expect(!screen.consent.allows(.textRefinement(.claude)))
    #expect(!screen.consent.allows(.editSelection(.claude)))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "未同意", "同意済み"])

    screen.setGranted(false, for: .transmission(.speechRecognition))
    #expect(!screen.consent.allows(.speechRecognition))
    #expect(screen.rows.map(\.statusLabel) == ["未同意", "未同意", "撤回済み"])
  }

  @Test("AC-06: 画面ごとの対象を重ねて渡しても、同じ行を二重に表示しない")
  func additionalScopesAreNotDuplicated() {
    let expected = ConsentScreenState.presentedScopes + ConsentScreenState.editModeScopes
    let screen = ConsentScreenState(
      additionalScopes: expected + ConsentScreenState.editModeScopes)

    #expect(screen.shownScopes == expected)
  }

  @Test(
    "AC-06: 送信機能のない対象に同意済みの状態を読んだら、撤回できるよう行を表示する",
    arguments: [
      ConsentScope.transmission(.textRefinement(.chatGPT)), .crossProviderFallback,
      .transmission(.speechRecognition), .transmission(.editSelection(.claude)),
    ])
  func showsGrantedHiddenScopeForRevocation(_ scope: ConsentScope) {
    var consent = ConsentState()
    consent.grant(scope)
    var screen = ConsentScreenState(consent: consent)
    #expect(screen.rows.last?.scope == scope)
    #expect(screen.rows.count == ConsentScreenState.presentedScopes.count + 1)

    screen.setGranted(false, for: scope)

    #expect(!screen.consent.isGranted(scope))
    #expect(screen.rows.count == ConsentScreenState.presentedScopes.count)
  }
}
