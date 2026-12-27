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

  @Test(
    "AC-06, AC-14, #50, #188: 画面ごとの対象（Edit Mode・ChatGPT への整形・クラウド STT）の行を、ほかの行とは別に表示し、個別に同意・撤回できる",
    arguments: [
      (
        ConsentScreenState.editModeScopes,
        [.transmission(.textRefinement(.claude)), .transmission(.editSelection(.claude))],
        CloudTransmission.editSelection(.claude)
      ),
      (
        ConsentScreenState.chatGPTRefinementScopes + ConsentScreenState.editModeScopes,
        [
          .transmission(.textRefinement(.claude)), .transmission(.textRefinement(.chatGPT)),
          .transmission(.editSelection(.claude)),
        ],
        .textRefinement(.chatGPT)
      ),
      (
        ConsentScreenState.editModeScopes + ConsentScreenState.cloudSpeechRecognitionScopes,
        [
          .transmission(.textRefinement(.claude)), .transmission(.editSelection(.claude)),
          .transmission(.speechRecognition),
        ],
        .speechRecognition
      ),
    ] as [([ConsentScope], [ConsentScope], CloudTransmission)])
  func editModeScopesAreShownSeparately(
    additionalScopes: [ConsentScope], shown: [ConsentScope], target: CloudTransmission
  ) {
    var screen = ConsentScreenState(additionalScopes: additionalScopes)
    /// 同意・撤回する行だけが `targetLabel` で、ほかの行は未同意のままの表示
    func labels(_ targetLabel: String) -> [String] {
      shown.map { $0 == .transmission(target) ? targetLabel : "未同意" }
    }

    #expect(screen.rows.map(\.scope) == shown)
    #expect(screen.rows.allSatisfy { $0.status == .notGranted })

    screen.setGranted(true, for: .transmission(target))
    #expect(screen.consent.allows(target))
    for case .transmission(let other) in shown where other != target {
      #expect(!screen.consent.allows(other))
    }
    #expect(screen.rows.map(\.statusLabel) == labels("同意済み"))

    screen.setGranted(false, for: .transmission(target))
    #expect(!screen.consent.allows(target))
    #expect(screen.rows.map(\.statusLabel) == labels("撤回済み"))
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
