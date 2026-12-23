import Foundation
import Testing

@testable import UtterCore

struct ConsentStateTests {
  static let statuses: [ConsentStatus] = [.notGranted, .granted, .revoked]

  /// 自動フォールバックの判定に関わる同意対象（フォールバックと、両プロバイダーへの整形）
  static let fallbackScopes: [ConsentScope] =
    [.crossProviderFallback]
    + CloudAIProviderKind.allCases.map { .transmission(.textRefinement($0)) }

  /// 同意の状態の組み合わせ。全対象の全組み合わせ（3^12 通り）は多すぎるため、次を合わせる。
  /// - フォールバックに関わる対象の全組み合わせ（3^3 通り）と、残りの対象を3通りにずらして割り当てたものの積。
  ///   残りの各対象は、どの状態にもなり、隣の対象とは違う状態になる
  /// - 1つの対象だけを各状態にし、ほかは未同意のもの
  static let statusCombinations: [[ConsentScope: ConsentStatus]] = {
    let others = ConsentScope.allCases.filter { !fallbackScopes.contains($0) }
    let fallbackCombinations = fallbackScopes.reduce([[ConsentScope: ConsentStatus]()]) {
      combinations, scope in
      combinations.flatMap { combination in
        statuses.map { combination.merging([scope: $0]) { $1 } }
      }
    }
    let shifted = fallbackCombinations.flatMap { combination in
      statuses.indices.map { shift in
        combination.merging(
          Dictionary(
            uniqueKeysWithValues: others.enumerated().map {
              ($1, statuses[($0 + shift) % statuses.count])
            })
        ) { $1 }
      }
    }
    let singles = ConsentScope.allCases.flatMap { scope in statuses.map { [scope: $0] } }
    return shifted + singles
  }()

  /// 送信元・送信先プロバイダーのすべての組み合わせ。
  static let providerPairs: [(CloudAIProviderKind, CloudAIProviderKind)] =
    CloudAIProviderKind.allCases.flatMap { source in
      CloudAIProviderKind.allCases.map { (source, $0) }
    }

  /// 操作の履歴から、指定した状態の `ConsentState` を作る。
  private static func state(_ statuses: [ConsentScope: ConsentStatus]) -> ConsentState {
    var state = ConsentState()
    for (scope, status) in statuses {
      switch status {
      case .notGranted:
        break
      case .granted:
        state.grant(scope)
      case .revoked:
        state.grant(scope)
        state.revoke(scope)
      }
    }
    return state
  }

  @Test("AC-06: 同意対象は送信先・送信内容ごとに区別される")
  func scopesAreDistinct() {
    // ケースの追加漏れを検知する: (Claude, ChatGPT) × (整形, Edit, Compose, 翻訳, 質問) + STT = 11、
    // それにフォールバックを加えて 12。
    #expect(Set(CloudTransmission.allCases).count == 11)
    #expect(Set(ConsentScope.allCases).count == 12)
    #expect(ConsentScope.allCases.count == 12)
    // 27 × 3 + 12 × 3
    #expect(Self.statusCombinations.count == 117)
  }

  @Test("AC-06: 既定は未同意", arguments: ConsentScope.allCases)
  func defaultIsNotGranted(_ scope: ConsentScope) {
    #expect(ConsentState().status(of: scope) == .notGranted)
  }

  @Test("AC-06: 既定ではどの送信も許可しない", arguments: CloudTransmission.allCases)
  func defaultDeniesTransmission(_ transmission: CloudTransmission) {
    #expect(!ConsentState().allows(transmission))
  }

  @Test("AI-04: クラウド間の自動フォールバックは既定で無効")
  func defaultDeniesFallback() {
    for (source, destination) in Self.providerPairs {
      #expect(!ConsentState().allowsFallback(from: source, to: destination))
    }
  }

  @Test("AI-04: 両プロバイダーに同意していても、フォールバックの同意がなければ切り替えない")
  func fallbackNeedsItsOwnConsent() {
    var state = ConsentState()
    for provider in CloudAIProviderKind.allCases {
      state.grant(.transmission(.textRefinement(provider)))
    }
    #expect(!state.allowsFallback(from: .claude, to: .chatGPT))
    #expect(!state.allowsFallback(from: .chatGPT, to: .claude))
  }

  @Test("AC-06: 同意している送信だけを許可する（未同意・撤回済みの組み合わせ）", arguments: statusCombinations)
  func allowsOnlyGrantedTransmissions(_ statuses: [ConsentScope: ConsentStatus]) {
    let state = Self.state(statuses)
    for transmission in CloudTransmission.allCases {
      let expected = statuses[.transmission(transmission)] == .granted
      #expect(state.allows(transmission) == expected)
    }
  }

  @Test(
    "AI-04: 自動フォールバックはその同意と切り替え元・先への同意がある場合だけ許可する（関わる対象の全組み合わせ）",
    arguments: statusCombinations)
  func allowsFallbackOnlyWithAllConsents(_ statuses: [ConsentScope: ConsentStatus]) {
    let state = Self.state(statuses)
    for (source, destination) in Self.providerPairs {
      let expected =
        source != destination
        && statuses[.crossProviderFallback] == .granted
        && statuses[.transmission(.textRefinement(source))] == .granted
        && statuses[.transmission(.textRefinement(destination))] == .granted
      #expect(state.allowsFallback(from: source, to: destination) == expected)
    }
  }

  @Test("AC-12: 撤回するとすぐに送信不可になり、他の同意は変わらない", arguments: ConsentScope.allCases)
  func revokeDeniesImmediately(_ scope: ConsentScope) {
    var state = Self.state(
      Dictionary(uniqueKeysWithValues: ConsentScope.allCases.map { ($0, .granted) }))
    #expect(state.isGranted(scope))

    state.revoke(scope)

    #expect(state.status(of: scope) == .revoked)
    #expect(!state.isGranted(scope))
    if case .transmission(let transmission) = scope {
      #expect(!state.allows(transmission))
    }
    for other in ConsentScope.allCases where other != scope {
      #expect(state.isGranted(other))
    }
  }

  @Test("AC-12: 撤回後に再び同意すると同意済みに戻る", arguments: ConsentScope.allCases)
  func regrantAfterRevoke(_ scope: ConsentScope) {
    var state = ConsentState()
    state.grant(scope)
    state.revoke(scope)
    state.grant(scope)

    #expect(state.status(of: scope) == .granted)
  }

  @Test("AC-12: 撤回済みの対象を再び撤回しても撤回済みのまま", arguments: ConsentScope.allCases)
  func revokeTwiceKeepsRevoked(_ scope: ConsentScope) {
    var state = ConsentState()
    state.grant(scope)
    state.revoke(scope)
    state.revoke(scope)

    #expect(state.status(of: scope) == .revoked)
  }

  @Test("AC-06: 未同意の対象を撤回しても未同意のまま", arguments: ConsentScope.allCases)
  func revokeWithoutGrantKeepsNotGranted(_ scope: ConsentScope) {
    var state = ConsentState()
    state.revoke(scope)

    #expect(state.status(of: scope) == .notGranted)
  }

  @Test("AC-06: AI 整形と Edit の選択テキストは別の同意として扱う")
  func refinementAndEditAreSeparate() {
    var state = ConsentState()
    state.grant(.transmission(.textRefinement(.claude)))

    #expect(state.allows(.textRefinement(.claude)))
    #expect(!state.allows(.editSelection(.claude)))
    #expect(!state.allows(.textRefinement(.chatGPT)))
    #expect(!state.allows(.speechRecognition))
  }
}

/// Compose の同意の行（iOS-11, #276）
struct ComposeConsentRowTests {
  @Test("iOS の画面には Compose の行があり、macOS の構成では未同意のとき出ない")
  func rows() {
    let ios = ConsentScreenState(additionalScopes: ConsentScreenState.composeScopes)
    #expect(ios.rows.map(\.scope).contains(.transmission(.compose(.claude))))
    let macOS = ConsentScreenState(additionalScopes: ConsentScreenState.macOSScopes)
    #expect(!macOS.rows.map(\.scope).contains(.transmission(.compose(.claude))))
    let disclosure = ConsentDisclosure(scope: .transmission(.compose(.claude)))
    #expect(disclosure.title.contains("話して文章を作る"))
    #expect(disclosure.notSent.contains("入力欄の既存本文"))
  }
}

/// 翻訳（TRN-*）と質問（ASK-*）の同意（#435）
struct TranslationAndAskConsentTests {
  @Test("AC-06, 7章: 翻訳と質問は、整形・Edit・Compose とも互いとも別の同意")
  func separateConsents() {
    #expect(CloudTransmission.allCases.contains(.translation(.claude)))
    #expect(CloudTransmission.allCases.contains(.ask(.claude)))
    var state = ConsentState()
    for provider in CloudAIProviderKind.allCases {
      state.grant(.transmission(.textRefinement(provider)))
      state.grant(.transmission(.editSelection(provider)))
      state.grant(.transmission(.compose(provider)))
    }
    #expect(!state.allows(.translation(.claude)))
    #expect(!state.allows(.ask(.claude)))

    state.grant(.transmission(.translation(.claude)))
    #expect(state.allows(.translation(.claude)))
    #expect(!state.allows(.ask(.claude)))
    #expect(!state.allows(.translation(.chatGPT)))

    state.grant(.transmission(.ask(.claude)))
    state.revoke(.transmission(.translation(.claude)))
    #expect(!state.allows(.translation(.claude)))
    #expect(state.allows(.ask(.claude)))
  }

  @Test("AC-06: 同意の状態は、すべての送信の種類で保存して読み戻せる", arguments: CloudTransmission.allCases)
  func roundTrips(_ transmission: CloudTransmission) throws {
    var state = ConsentState()
    state.grant(.transmission(transmission))
    let decoded = try JSONDecoder().decode(
      ConsentState.self, from: try JSONEncoder().encode(state))
    #expect(decoded == state)
    #expect(decoded.allows(transmission))
  }

  @Test("AC-06: 翻訳・質問を足す前に保存した同意を読める。翻訳・質問は未同意のまま（#435）")
  func readsConsentSavedBeforeTranslationAndAsk() throws {
    // #435 より前の形式で、Edit と Compose に同意した状態
    let saved = #"""
      {"statuses":[{"transmission":{"_0":{"editSelection":{"_0":{"claude":{}}}}}},{"granted":{}},\#
      {"transmission":{"_0":{"compose":{"_0":{"claude":{}}}}}},{"granted":{}}]}
      """#
    let state = try JSONDecoder().decode(ConsentState.self, from: Data(saved.utf8))
    #expect(state.allows(.editSelection(.claude)))
    #expect(state.allows(.compose(.claude)))
    #expect(!state.allows(.translation(.claude)))
    #expect(!state.allows(.ask(.claude)))
  }

  @Test("AC-06, TRN-07, ASK-06, iTRN-02: macOS の同意の画面には翻訳と質問の行が出る。iOS の画面には翻訳だけが出る")
  func rows() {
    let macOS = ConsentScreenState(additionalScopes: ConsentScreenState.macOSScopes).rows.map(
      \.scope)
    #expect(macOS.contains(.transmission(.translation(.claude))))
    #expect(macOS.contains(.transmission(.ask(.claude))))
    let ios = ConsentScreenState(additionalScopes: ConsentScreenState.iOSScopes).rows.map(
      \.scope)
    #expect(ios.contains(.transmission(.compose(.claude))))
    #expect(ios.contains(.transmission(.translation(.claude))))
    #expect(!ios.contains(.transmission(.ask(.claude))))
  }

  @Test("CTX-03: 説明は何を・どこへ送るかを示し、前面のアプリの名前などを送らないと示す")
  func disclosures() {
    let translation = ConsentDisclosure(scope: .transmission(.translation(.claude)))
    #expect(translation.title.contains("翻訳"))
    #expect(translation.content.contains("選んだ・打ったテキスト"))
    #expect(translation.content.contains("続きの質問"))
    #expect(translation.destination == "Anthropic（Claude API）")
    let ask = ConsentDisclosure(scope: .transmission(.ask(.claude)))
    #expect(ask.title.contains("質問"))
    #expect(ask.content.contains("打った質問"))
    #expect(ask.content.contains("選択テキスト"))
    #expect(ask.content.contains("クリップボード"))
    #expect(ask.destination == "Anthropic（Claude API）")
    for disclosure in [translation, ask] {
      #expect(disclosure.notSent.contains("前面のアプリの名前"))
      #expect(disclosure.notSent.contains("ウィンドウタイトル"))
      #expect(disclosure.notSent.contains("URL"))
      #expect(disclosure.note?.contains("別の同意") == true)
    }
  }
}
