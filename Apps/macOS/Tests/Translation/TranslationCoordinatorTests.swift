import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳のアプリ側の流れ（2.8節 TRN-01〜05・07・08, #441）。AX・パネル・クラウド AI は Stub に置き換え、ネットワークに出ない
@MainActor
struct TranslationCoordinatorTests {
  private static let target = InsertionTargetID(rawValue: "translated")
  private static let app = "com.example.chat"
  /// 「Hello. Thanks.」の「Thanks.」（UTF-16 で 7〜13）を選択した入力欄
  private static let value = "Hello. Thanks."
  private static let selected = FieldSnapshot.Selection(location: 7, length: 7)

  let log = InsertionLog()
  let field = FakeTextField(
    value: TranslationCoordinatorTests.value, selection: TranslationCoordinatorTests.selected)
  let inspector = StubInspector(
    targets: [
      FocusedInsertionTarget(
        id: TranslationCoordinatorTests.target, app: TranslationCoordinatorTests.app,
        secureField: .off)
    ],
    recorded: TranslationCoordinatorTests.target)
  let permissions = StubPermissions()
  let presenter = StubTranslationPresenter()
  let sender = StubTranslationRequestSender()
  let speaker = StubTranslationSpeaker()
  let clock: StubClock
  let selectionField: StubEditField

  init() {
    clock = StubClock(log: log)
    selectionField = StubEditField(field: field, target: Self.target, log: log)
    sender.events = { request in Self.answer(for: request) }
  }

  private static let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
  private static let polite = TranslationCandidate(tone: .polite, text: "ありがとうございます。")

  /// 訳案を2つ、届いた順に返す
  private static func answer(for request: TranslationRequest) -> [TranslationEvent] {
    [
      .partial(
        TranslationDraft(
          candidates: [natural], inProgress: .natural, note: nil, backTranslation: nil)),
      .partial(
        TranslationDraft(
          candidates: [natural, TranslationCandidate(tone: .polite, text: "ありがとう")],
          inProgress: .polite, note: nil, backTranslation: nil)),
      .finished(
        TranslationResult(
          candidates: [natural, polite], note: "解説", backTranslation: nil, usage: nil)),
    ]
  }

  private func coordinator(
    detected: DetectedLanguage = .language(.english),
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() }
  ) -> TranslationCoordinator {
    TranslationCoordinator(
      inspector: inspector, field: selectionField, permissions: permissions, clock: clock,
      detector: StubLanguageDetector(detected), presenter: presenter, sender: sender,
      speaker: speaker, sensitivePolicy: sensitivePolicy)
  }

  /// 始めて、訳案が届き終わるまで待つ
  private func translated(
    _ coordinator: TranslationCoordinator, closesAfterReplace: Bool = true
  ) async {
    sender.storedPreferences.closesAfterReplace = closesAfterReplace
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
  }

  // MARK: 開始

  @Test("TRN-02 / 例外9: パスワード欄では選択を読まず、送らず、通知だけ出して終える")
  func sensitiveFieldAtStart() async {
    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)]
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }

    #expect(coordinator.begin() == .sensitiveInput([.secureField]))
    await coordinator.waitForTranslation()

    #expect(presenter.notices == [.couldNotStart(.sensitiveInput([.secureField]))])
    #expect(presenter.panels.isEmpty)
    #expect(sender.requests.isEmpty)
    #expect(finished == 1)
  }

  @Test("TRN-02: 値と選択範囲を確かめられない場所（Electron 製アプリの本文など）では、選んだ文だけで訳し、置き換えずにコピーだけ使える")
  func readOnlySelectionTranslatesWithoutReplacing() async {
    field.readable = false
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.source == "Thanks.")
    #expect(coordinator.content?.canReplace == false)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(field.value == Self.value)
  }

  @Test("TRN-02・14: 選んだ文を読めなければ、送らずに空のウィンドウを開いて理由を出す")
  func unreadableSelectionDoesNotStart() async {
    field.readable = false
    selectionField.selectedTextReadable = false
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }

    #expect(coordinator.begin() == .selectionUnreadable)
    #expect(presenter.notices == [.openedWithoutSelection])
    #expect(coordinator.isOpen)
    #expect(presenter.emptyCount == 1)
    #expect(presenter.panels.isEmpty)
    #expect(sender.requests.isEmpty)
    #expect(finished == 0)
  }

  @Test("TRN-02: 入力欄の選択が空でも、入力欄を含む本文で選んだ文があれば、その文で訳す（Electron 製のチャットアプリ）。置き換えない")
  func documentSelectionWithEmptyFieldSelection() async {
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    selectionField.document = .text("Selected in the page.")
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(coordinator.content?.source == "Selected in the page.")
    #expect(coordinator.content?.canReplace == false)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(field.value == Self.value)
  }

  @Test("TRN-02: 入力欄の選択中の文を読めなくても、本文で選んだ文があれば訳す")
  func documentSelectionWithUnreadableField() async {
    field.readable = false
    selectionField.selectedTextReadable = false
    selectionField.document = .text("Selected in the page.")
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(coordinator.content?.source == "Selected in the page.")
    #expect(coordinator.content?.canReplace == false)
  }

  @Test("TRN-02: 入力欄でも本文でも選んでいなければ（本文が空白だけを含む）、選択なしで始めない")
  func noSelectionAnywhere() {
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    let coordinator = coordinator()
    #expect(coordinator.begin() == .noSelection)
    selectionField.document = .empty
    #expect(coordinator.begin() == .noSelection)
    selectionField.document = .text("  \n")
    #expect(coordinator.begin() == .noSelection)
    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-02: 入力欄で選んでいれば、本文の選択より入力欄を使う")
  func fieldSelectionWinsOverDocument() async {
    selectionField.document = .text("Selected in the page.")
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(coordinator.content?.source == "Thanks.")
    #expect(coordinator.content?.canReplace == true)
  }

  @Test("TRN-02: 入力欄で選んだ文は、これまでどおり置き換えられる")
  func editableSelectionCanReplace() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.canReplace == true)
  }

  @Test("TRN-14: 選択がなければ、送らず・通知せずに空のウィンドウを開く")
  func noSelection() async {
    field.selection = FieldSnapshot.Selection(location: 7, length: 0)
    let coordinator = coordinator()

    #expect(coordinator.begin() == .noSelection)
    #expect(coordinator.isOpen)
    #expect(presenter.emptyCount == 1)
    #expect(presenter.notices.isEmpty)
    #expect(sender.requests.isEmpty)
  }

  @Test("TRN-14: 入力欄が見つからないときも、空のウィンドウを開く")
  func missingTargetOpensEmptyWindow() {
    inspector.targets = []
    let coordinator = coordinator()

    #expect(coordinator.begin() == .targetMissing)
    #expect(coordinator.isOpen)
    #expect(presenter.emptyCount == 1)
    #expect(presenter.notices.isEmpty)
  }

  // MARK: 気軽に聞くから渡す（ASK-09, #447）

  /// 聞くパネルで「Thanks.」を添えたときの選択
  private func handoff(
    range: FieldSnapshot.Selection = TranslationCoordinatorTests.selected,
    text: String = "Thanks.", sameField: Bool = true, checks: HandoffChecks = HandoffChecks()
  ) -> TranslationHandoff {
    TranslationHandoff(
      range: range, text: text,
      isSameField: {
        checks.count += 1
        return sameField
      })
  }

  @Test("ASK-09: 添えたときと同じ入力欄・同じ範囲・同じ文なら、その選択で翻訳を始め、翻訳の送信経路で1回だけ送る")
  func handoffStartsWithSameSelection() async {
    let coordinator = coordinator()

    #expect(coordinator.begin(handoff: handoff()) == nil)
    await coordinator.waitForTranslation()

    #expect(presenter.notices.isEmpty)
    #expect(presenter.panels.first?.source == "Thanks.")
    #expect(sender.requests.count == 1)
    #expect(sender.requests.first?.source == "Thanks.")
  }

  @Test("ASK-09: 前面の入力欄が添えたときと違えば、始めず、送らず、理由を出す")
  func handoffRejectsOtherField() async {
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }

    #expect(coordinator.begin(handoff: handoff(sameField: false)) == nil)
    await coordinator.waitForTranslation()

    #expect(presenter.notices == [.selectionChangedSinceAsk])
    #expect(presenter.panels.isEmpty)
    #expect(sender.requests.isEmpty)
    #expect(finished == 1)
    #expect(!coordinator.isOpen)
  }

  @Test(
    "ASK-09: 範囲・文が添えたときと違えば始めない",
    arguments: [
      (FieldSnapshot.Selection(location: 0, length: 6), "Hello."),
      (FieldSnapshot.Selection(location: 7, length: 7), "Thank!"),
    ])
  func handoffRejectsChangedSelection(range: FieldSnapshot.Selection, text: String) async {
    let coordinator = coordinator()

    coordinator.begin(handoff: handoff(range: range, text: text))
    await coordinator.waitForTranslation()

    #expect(presenter.notices == [.selectionChangedSinceAsk])
    #expect(sender.requests.isEmpty)
  }

  @Test("ASK-09: 選択がなくなっていた・読めないときも、添えたときと違うとして始めない")
  func handoffRejectsMissingSelection() async {
    field.selection = FieldSnapshot.Selection(location: 7, length: 0)
    let coordinator = coordinator()

    #expect(coordinator.begin(handoff: handoff()) == .noSelection)

    #expect(presenter.notices == [.selectionChangedSinceAsk])
    #expect(sender.requests.isEmpty)
  }

  @Test("ASK-09: アクセシビリティが未許可なら、渡されたときも許可の理由を出す")
  func handoffKeepsPermissionNotice() {
    permissions.accessibility = false
    let coordinator = coordinator()

    #expect(coordinator.begin(handoff: handoff()) == .accessibilityNotTrusted)

    #expect(presenter.notices == [.couldNotStart(.accessibilityNotTrusted)])
    #expect(sender.requests.isEmpty)
  }

  @Test("ASK-09 / TRN-02: パスワード欄なら、選択を読まず、入力欄も比べずに終える")
  func handoffChecksSensitivityFirst() async {
    inspector.targets = [FocusedInsertionTarget(id: Self.target, app: Self.app, secureField: .on)]
    let coordinator = coordinator()
    let checks = HandoffChecks()

    #expect(
      coordinator.begin(handoff: handoff(checks: checks)) == .sensitiveInput([.secureField]))

    #expect(presenter.notices == [.couldNotStart(.sensitiveInput([.secureField]))])
    #expect(checks.count == 0)
    #expect(sender.requests.isEmpty)
  }

  @Test("ASK-09: 渡したときも翻訳側の確認を省かない。翻訳の同意がなければ送らず、理由を出す")
  func handoffKeepsTranslationChecks() async {
    sender.unavailable = .consentNotGranted
    let coordinator = coordinator()

    coordinator.begin(handoff: handoff())
    await coordinator.waitForTranslation()

    #expect(sender.requests.isEmpty)
    #expect(presenter.panels.last?.phase == .problem(.consentNotGranted))
  }

  @Test("ASK-10: 渡した選択の文字列表現・リフレクションに本文を出さない")
  func handoffHidesText() {
    let value = handoff(text: "秘密の本文")
    #expect(!String(describing: value).contains("秘密"))
    #expect(!String(reflecting: value).contains("秘密"))
    #expect(!Mirror(reflecting: value).children.contains { "\($0.value)".contains("秘密") })
  }

  @Test("TRN-03: 原文と判定した言語を先に出し、訳案は届いた順に埋める。主役は「自然」")
  func showsSourceFirstThenCandidates() async {
    let coordinator = coordinator()
    await translated(coordinator)

    let first = presenter.panels[0]
    #expect(first.source == "Thanks.")
    #expect(first.sourceLanguage == .english)
    #expect(first.target == .japanese)
    #expect(first.candidates.isEmpty)
    #expect(first.phase == .translating)
    // 途中の訳案は届いた分だけ出す。届いている途中の案は選ばない
    #expect(presenter.panels.contains { $0.candidates.count == 1 && $0.phase == .translating })
    let last = presenter.panels.last
    #expect(last?.candidates == [Self.natural, Self.polite])
    #expect(last?.note == "解説")
    #expect(last?.selectedTone == .natural)
    #expect(sender.requests.count == 1)
    #expect(sender.requests.first?.source == "Thanks.")
    #expect(sender.requests.first?.style == .concise)
    #expect(sender.requests.first?.dictionaryTerms == ["utter"])
  }

  @Test("CTX-03, TRN-03: 前面のアプリの文体を使わない設定なら、スタイル区分を送らない。最初の翻訳は自然な訳1案だけを求める")
  func followsPreferences() async {
    sender.storedPreferences.usesAppStyle = false
    // 前の版の「表示するトーン」の保存値があっても、最初の翻訳では使わない（ほかのトーンは言い直しで求める）
    sender.storedPreferences.tones = ["casual", "polite"]
    await translated(coordinator())

    #expect(sender.requests.first?.style == nil)
    #expect(sender.requests.first?.tones == [.natural])
  }

  @Test("7章: 送る直前に、選択を読んだ入力欄で判定し直し、パスワード欄になっていたら送らない")
  func rechecksSensitivityBeforeSending() async {
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    selectionField.secure = .on
    await coordinator.waitForTranslation()

    #expect(sender.decisions.count == 1)
    #expect(sender.decisions.first?.allowsCloudTransmission == false)
    #expect(sender.requests.isEmpty)
    #expect(coordinator.content?.phase == .problem(.sensitiveInput))
  }

  // MARK: 訳す先

  @Test("例外7: 原文が訳す先と同じ言語なら送らず、別の言語を選ぶと訳し直して次回の初期値にする")
  func alreadyInTarget() async {
    sender.storedPreferences.defaultTarget = "en"
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .alreadyInTarget)
    #expect(sender.decisions.isEmpty)

    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
    #expect(sender.requests.map(\.targetLanguage) == [.korean])
    #expect(sender.rememberedTargets == [.korean])
  }

  @Test("#441: 訳す先の初期値は、直前に選んだ言語、原文が日本語なら日本語のときの訳す先、ほかは既定の順に決める")
  func initialTarget() {
    var preferences = TranslationPreferences(defaultTarget: "ja", targetForJapanese: "en")
    #expect(
      TranslationCoordinator.initialTarget(for: .language(.english), preferences: preferences)
        == .japanese)
    #expect(
      TranslationCoordinator.initialTarget(for: .language(.japanese), preferences: preferences)
        == .english)
    #expect(
      TranslationCoordinator.initialTarget(for: .unknown, preferences: preferences) == .japanese)

    preferences.lastTarget = "ko"
    #expect(
      TranslationCoordinator.initialTarget(for: .language(.english), preferences: preferences)
        == .korean)
    // 原文が直前に選んだ言語なら、原文の言語で決める
    #expect(
      TranslationCoordinator.initialTarget(for: .language(.korean), preferences: preferences)
        == .japanese)
  }

  // MARK: 送れない・失敗

  @Test("TRN-08 / 例外8: 同意がなければ送らず、設定を開ける理由を出す。「もう一度」は出さない")
  func notSent() async {
    sender.unavailable = .consentNotGranted
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .problem(.consentNotGranted))
    #expect(TranslationProblem.consentNotGranted.settingsDestination == .consent)
    #expect(!TranslationProblem.consentNotGranted.canRetry)
    coordinator.retry()
    await coordinator.waitForTranslation()
    #expect(sender.decisions.count == 1)
  }

  @Test("TRN-07 / 例外10: 失敗しても自動で送り直さず、「もう一度」でだけ送り直す")
  func retriesOnlyByUser() async {
    sender.events = { _ in [.failed(.stream(.provider(.timeout)))] }
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .problem(.failed))
    #expect(sender.requests.count == 1)

    sender.events = { request in Self.answer(for: request) }
    coordinator.retry()
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .finished)
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-09: 原文が文字数の上限を超えるなら送らず、理由を出す")
  func sourceTooLong() async {
    let long = String(repeating: "a", count: TranslationLimits.maxSourceCharacters + 1)
    field.value = long
    field.selection = FieldSnapshot.Selection(location: 0, length: long.utf16.count)
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .problem(.sourceTooLong))
    #expect(sender.decisions.isEmpty)
  }

  @Test("TRN-08: 送信経路の失敗を、パネルに出す理由にする")
  func mapsFailures() {
    #expect(TranslationProblem(.stream(.consentNotGranted)) == .consentNotGranted)
    #expect(TranslationProblem(.stream(.sensitiveInputSuppressed)) == .sensitiveInput)
    #expect(TranslationProblem(.stream(.provider(.budgetExceeded))) == .budgetExceeded)
    #expect(TranslationProblem(.stream(.provider(.budgetUnverifiable))) == .budgetUnavailable)
    #expect(TranslationProblem(.stream(.provider(.authenticationExpired))) == .apiKeyRejected)
    #expect(TranslationProblem(.stream(.truncated)) == .failed)
    // URL 翻訳でページを読めなかったときは、設定を直す案内を出さず「もう一度」を出す（TRN-19）
    let page = TranslationProblem(TranslationFailure.stream(.pageUnavailable(.notAccessible)))
    #expect(page == .pageUnavailable)
    #expect(page?.canRetry == true)
    #expect(page?.settingsDestination == nil)
    #expect(TranslationProblem(.request(.sourceTooLong)) == .sourceTooLong)
    #expect(TranslationProblem(.request(.alreadyInTarget)) == nil)
  }

  // MARK: 選ぶ・コピー

  @Test("#441: Tab で次の訳案を選び、最後の次は最初に戻る。⌘C で選んでいる訳案をコピーする")
  func selectAndCopy() async {
    let coordinator = coordinator()
    await translated(coordinator)

    coordinator.selectNext()
    #expect(coordinator.content?.selectedTone == .polite)
    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy("ありがとうございます。"))
    coordinator.selectNext()
    #expect(coordinator.content?.selectedTone == .natural)
  }

  // MARK: 置き換え

  @Test("TRN-04 / 例外4: 選んだ訳案で置き換えて読み戻し、置き換えた後に閉じる設定なら閉じる")
  func replaces() async {
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }
    await translated(coordinator)

    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(field.value == "Hello. ありがとう。")
    #expect(presenter.notices == [.replaced(verified: true)])
    #expect(presenter.dismissed)
    #expect(!coordinator.isOpen)
    #expect(coordinator.canUndo)
    #expect(finished == 1)
  }

  @Test("TRN-04 / TRN-06: 全体が届いて検証を通るまでは、途中の訳案で置き換えもコピーもしない")
  func doesNotApplyUnverifiedCandidates() async {
    let natural = TranslationCandidate(tone: .natural, text: "ありがとう。")
    // 途中の訳案が届いた後、最後の検証で棄却される
    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [natural, TranslationCandidate(tone: .polite, text: "あり")],
            inProgress: .polite, note: nil, backTranslation: nil)),
        .failed(.validation(.malformed)),
      ]
    }
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.selectedTone == .natural)
    #expect(coordinator.content?.applicableCandidate == nil)
    #expect(await coordinator.replace() == .noCandidate)
    #expect(!coordinator.copySelected())
    #expect(field.value == "Hello. Thanks.")
  }

  @Test("TRN-04 / 例外5: 書き込んでも反映されなければ、置き換えずに訳案を退避する")
  func replacementIgnored() async {
    field.axBehavior = .ignored
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(await coordinator.replace() == .fallback(.replacementFailed))
    #expect(field.value == Self.value)
    #expect(presenter.fallbacks == [.fallback("ありがとう。", .replacementFailed)])
    #expect(!coordinator.canUndo)
  }

  @Test("TRN-04 / 例外6: 原文が書き換えられていたら上書きせず、訳案をコピーできる形で退避する")
  func sourceChanged() async {
    let coordinator = coordinator()
    await translated(coordinator)
    field.value = "Hello. Thanks!!"

    #expect(await coordinator.replace() == .fallback(.selectionChanged))
    #expect(field.value == "Hello. Thanks!!")
    #expect(presenter.fallbacks == [.fallback("ありがとう。", .selectionChanged)])
    #expect(!coordinator.isOpen)
  }

  @Test("#441: 置き換えた後に別の訳案で置き換え直せる。元に戻すと最初の原文に戻る")
  func replacesAgainThenUndo() async {
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)

    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(coordinator.content?.replacedTone == .natural)
    #expect(coordinator.content?.canUndo == true)
    coordinator.selectNext()
    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(field.value == "Hello. ありがとうございます。")

    #expect(await coordinator.undo() == .restored(.verified(.accessibility)))
    #expect(field.value == Self.value)
    #expect(coordinator.content?.replacedTone == nil)
    #expect(coordinator.content?.canUndo == false)
    #expect(await coordinator.undo() == .nothingToUndo)
  }

  @Test("#441: 置き換えた後に訳し直すと、同じトーンの新しい訳案でも置き換えられ、元に戻すは出したまま、元に戻すと最初の原文に戻る")
  func replacesSameToneAfterRetranslation() async {
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))

    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "감사합니다.")], note: nil,
            backTranslation: nil, usage: nil))
      ]
    }
    coordinator.chooseTarget(.korean)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.replacedTone == nil)
    // 訳し直しても、元に戻せる置き換えは残っている
    #expect(coordinator.content?.canUndo == true)
    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(field.value == "Hello. 감사합니다.")

    #expect(await coordinator.undo() == .restored(.verified(.accessibility)))
    #expect(field.value == Self.value)
  }

  // MARK: 元に戻す

  @Test("TRN-05: 置き換えた範囲が訳案のままなら原文へ書き戻す")
  func undo() async {
    let coordinator = coordinator()
    await translated(coordinator)
    _ = await coordinator.replace()

    #expect(await coordinator.undo() == .restored(.verified(.accessibility)))
    #expect(field.value == Self.value)
    #expect(presenter.notices.last == .restored(verified: true))
  }

  @Test("TRN-05: 置き換えた後に書き換えられていたら上書きせず、原文を退避する")
  func undoAfterChange() async {
    let coordinator = coordinator()
    await translated(coordinator)
    _ = await coordinator.replace()
    field.value = "Hello. ありがとう!!"

    #expect(await coordinator.undo() == .fallback(.changedSinceCommit))
    #expect(field.value == "Hello. ありがとう!!")
    #expect(presenter.fallbacks.last == .fallback("Thanks.", .changedSinceCommit))
  }

  @Test("TRN-05: アプリの ⌘Z ですでに戻っていれば何もしない")
  func alreadyRestored() async {
    let coordinator = coordinator()
    await translated(coordinator)
    _ = await coordinator.replace()
    field.value = Self.value

    #expect(await coordinator.undo() == .alreadyRestored)
    #expect(presenter.notices.last == .alreadyRestored)
  }

  @Test("#441: 新しい翻訳を始めると、前の置き換えは元に戻せなくなる")
  func newTranslationDropsUndo() async {
    let coordinator = coordinator()
    await translated(coordinator)
    _ = await coordinator.replace()
    field.selection = FieldSnapshot.Selection(location: 0, length: 6)

    #expect(coordinator.begin() == nil)
    #expect(!coordinator.canUndo)
    #expect(await coordinator.undo() == .nothingToUndo)
  }

  // MARK: 読み上げ

  @Test("#443: 訳案を読み上げ、もう一度押すと止める。最後まで読んだら読み上げ中の表示を消す")
  func speaksAndStops() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.canSpeak == true)

    coordinator.toggleSpeech(.polite)
    #expect(speaker.spoken.map(\.text) == ["ありがとうございます。"])
    #expect(speaker.spoken.map(\.language) == [coordinator.content?.target])
    #expect(coordinator.content?.speakingTone == .polite)
    // 読み上げた訳案を選ぶ
    #expect(coordinator.content?.selectedTone == .polite)

    coordinator.toggleSpeech(.polite)
    #expect(coordinator.content?.speakingTone == nil)
    #expect(speaker.stopCount >= 1)

    coordinator.toggleSpeech(.natural)
    speaker.finishes.last?()
    #expect(coordinator.content?.speakingTone == nil)
    #expect(speaker.spoken.count == 2)
  }

  @Test("#443: 止めた後に前の読み上げの「読み終えた」が届いても、今の読み上げの表示を消さない")
  func ignoresLateFinish() async {
    let coordinator = coordinator()
    await translated(coordinator)

    coordinator.toggleSpeech(.natural)
    coordinator.toggleSpeech(.polite)
    speaker.finishes.first?()

    #expect(coordinator.content?.speakingTone == .polite)
  }

  @Test("#443: 別の訳案を選ぶ・訳し直す・閉じると読み上げを止める")
  func stopsSpeakingOnChange() async {
    let coordinator = coordinator()
    await translated(coordinator)

    coordinator.toggleSpeech(.natural)
    let stopsBeforeSelect = speaker.stopCount
    coordinator.selectNext()
    #expect(coordinator.content?.speakingTone == nil)
    #expect(speaker.stopCount > stopsBeforeSelect)

    coordinator.toggleSpeech(.polite)
    // 読み上げている訳案を選び直しても止めない
    let stopsBeforeReselect = speaker.stopCount
    coordinator.select(.polite)
    #expect(coordinator.content?.speakingTone == .polite)
    #expect(speaker.stopCount == stopsBeforeReselect)

    // 訳し直す（同じ訳す先を選び直す）
    coordinator.chooseTarget(.japanese)
    #expect(coordinator.content?.speakingTone == nil)
    await coordinator.waitForTranslation()

    coordinator.toggleSpeech(.natural)
    #expect(coordinator.content?.speakingTone == .natural)
    let stopsBeforeClose = speaker.stopCount
    coordinator.close()
    #expect(speaker.stopCount > stopsBeforeClose)
  }

  @Test("#443: 声のない言語では読み上げを出さず、押されても読み上げない")
  func noVoiceNoSpeech() async {
    speaker.voices = []
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(coordinator.content?.canSpeak == false)
    coordinator.toggleSpeech(.natural)
    #expect(speaker.spoken.isEmpty)
    #expect(coordinator.content?.speakingTone == nil)
  }

  @Test("#443: 訳す先を声のある言語に切り替えると読み上げを出す")
  func canSpeakFollowsTarget() async {
    speaker.voices = [.korean]
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.canSpeak == false)

    coordinator.chooseTarget(.korean)
    #expect(coordinator.content?.canSpeak == true)
  }

  @Test("#443: 届いている途中の訳案は読み上げない")
  func doesNotSpeakInProgressCandidate() async {
    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [TranslationCandidate(tone: .natural, text: "ありが")],
            inProgress: .natural, note: nil, backTranslation: nil))
      ]
    }
    sender.keepsOpen = true
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await waitUntil { coordinator.content?.candidates.isEmpty == false }

    coordinator.toggleSpeech(.natural)
    #expect(speaker.spoken.isEmpty)
    sender.openStream?.finish()
    await coordinator.waitForTranslation()
  }

  @Test("TRN-14: 訳している途中に中断すると、届いた分を捨てて履歴に残さず、もう一度試せる形にする。遅れて届いた分は出さない")
  func cancelsTranslation() async {
    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [TranslationCandidate(tone: .natural, text: "ありが")],
            inProgress: .natural, note: nil, backTranslation: nil))
      ]
    }
    sender.keepsOpen = true
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await waitUntil { coordinator.content?.candidates.isEmpty == false }
    #expect(coordinator.content?.canCancelTranslation == true)

    coordinator.cancelTranslation()
    #expect(coordinator.content?.phase == .problem(.cancelled))
    #expect(coordinator.content?.candidates.isEmpty == true)
    #expect(coordinator.content?.canCancelTranslation == false)

    // 止めたあとに届いた分は出さず、履歴にも残さない
    sender.openStream?.yield(
      .finished(
        TranslationResult(
          candidates: [TranslationCandidate(tone: .natural, text: "ありがとう。")],
          note: nil, backTranslation: nil, usage: nil)))
    sender.openStream?.finish()
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.phase == .problem(.cancelled))

    // もう一度試せる
    sender.keepsOpen = false
    coordinator.retry()
    #expect(coordinator.content?.phase != .problem(.cancelled))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
  }

  @Test("#443: 別の訳案が届いている途中に読み上げ、その後で失敗したら、失敗を出す前に読み上げを止める")
  func stopsSpeakingOnFailure() async {
    sender.keepsOpen = true
    sender.events = { _ in
      [
        .partial(
          TranslationDraft(
            candidates: [
              TranslationCandidate(tone: .natural, text: "ありがとう。"),
              TranslationCandidate(tone: .polite, text: "あり"),
            ],
            inProgress: .polite, note: nil, backTranslation: nil))
      ]
    }
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    for _ in 0..<200 where coordinator.content?.candidates.isEmpty ?? true {
      await Task.yield()
    }

    coordinator.toggleSpeech(.natural)
    #expect(coordinator.content?.speakingTone == .natural)
    let stopsBeforeFailure = speaker.stopCount
    sender.openStream?.yield(.failed(.stream(.provider(.timeout))))
    sender.openStream?.finish()
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.phase == .problem(.failed))
    #expect(coordinator.content?.speakingTone == nil)
    #expect(speaker.stopCount > stopsBeforeFailure)
  }

  // MARK: 言い直す・戻し訳

  private static let politer = TranslationCandidate(tone: .natural, text: "ありがとうございます!")
  private static let politest = TranslationCandidate(tone: .polite, text: "誠にありがとうございます。")

  /// 言い直し・戻し訳の依頼に返す出来事。最初の翻訳は `answer(for:)`
  private static func followUp(_ request: TranslationRequest) -> [TranslationEvent] {
    switch request.kind {
    case .translate, .readPage, .proofread, .conversation, .conversationReply:
      answer(for: request)
    case .adjust:
      [
        .partial(
          TranslationDraft(
            candidates: [politer], inProgress: .polite, note: nil, backTranslation: nil)),
        .finished(
          TranslationResult(
            candidates: [politer, politest], note: "言い直し", backTranslation: nil, usage: nil)),
      ]
    case .backTranslate:
      [
        .partial(
          TranslationDraft(candidates: [], inProgress: nil, note: nil, backTranslation: "Than")),
        .finished(
          TranslationResult(candidates: [], note: nil, backTranslation: "Thanks.", usage: nil)),
      ]
    case .simplify:
      [
        .partial(
          TranslationDraft(
            candidates: [], inProgress: nil, note: nil, backTranslation: nil, plain: "## お礼")),
        .finished(
          TranslationResult(
            candidates: [], note: nil, backTranslation: nil, plain: "## お礼\n- ありがとう", usage: nil)),
      ]
    }
  }

  // MARK: わかりやすく（TRN-18）

  @Test("TRN-18: 「わかりやすく」を初めて開くと選んでいる訳案を材料に1回だけ送り、開き直しても送らない")
  func simplifyOnce() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)

    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.kind == .simplify(Self.natural))
    #expect(coordinator.content?.resultTab == .plain)
    #expect(coordinator.content?.plain?.text == "## お礼\n- ありがとう")
    #expect(coordinator.content?.plain?.isFinished == true)
    // わかりやすくは訳案を変えない
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])

    coordinator.selectResultTab(.translation)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
    #expect(coordinator.content?.resultTab == .plain)
  }

  @Test("TRN-18: 「わかりやすく」のタブではわかりやすくした文をコピーし、置き換えない")
  func simplifyCopiesOnly() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()

    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy("## お礼\n- ありがとう"))
    #expect(await coordinator.replace() == .noCandidate)

    coordinator.selectResultTab(.translation)
    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy(Self.natural.text))
  }

  @Test("TRN-18: 「わかりやすく」のタブで別の訳案を選ぶと「翻訳」のタブに戻り、前の訳案のわかりやすくをコピーしない")
  func simplifyLeavesTabOnOtherTone() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()

    coordinator.selectNext()
    #expect(coordinator.content?.selectedTone == Self.polite.tone)
    #expect(coordinator.content?.resultTab == .translation)
    #expect(coordinator.content?.applicablePlainText == nil)
    #expect(coordinator.copySelected())
    #expect(presenter.events.last == .copy(Self.polite.text))

    // 押し直すと、選んでいる訳案で送り直す
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.kind == .simplify(Self.polite))
  }

  @Test("TRN-07, TRN-18: 別の訳案のわかりやすくしかないときは、ほかに送っている間「わかりやすく」を押せず、その送信を止めない")
  func simplifyWaitsForOtherSending() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    coordinator.selectNext()

    coordinator.toggleBackTranslation(Self.polite.tone)
    #expect(coordinator.content?.isSending == true)
    #expect(coordinator.content?.canShowPlain == false)
    coordinator.selectResultTab(.plain)
    #expect(coordinator.content?.resultTab == .translation)
    await coordinator.waitForTranslation()
    // わかりやすくは最初の1回だけ送り、戻し訳は止めずに届き終える
    let simplifyCount = sender.requests.filter {
      if case .simplify = $0.kind { true } else { false }
    }.count
    #expect(simplifyCount == 1)
    #expect(sender.requests.last?.kind == .backTranslate(Self.polite))
    #expect(coordinator.content?.backTranslation?.isRunning == false)
    #expect(coordinator.content?.isSending == false)
  }

  @Test("TRN-14: 後ろへ下がったウィンドウで選んだ文を訳し直すと、前の翻訳の元に戻せる置き換えを手放す")
  func translatingIntoOpenWindowDropsUndo() async {
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(coordinator.canUndo)

    // 同じ入力欄で別の文を選び直して、開いたままのウィンドウで訳す
    field.value = "Hello. Thanks."
    field.selection = FieldSnapshot.Selection(location: 7, length: 7)
    #expect(coordinator.beginInOpenWindow() == nil)
    #expect(!coordinator.canUndo)
    // 前の翻訳の原文・状況の編集はやめる（新しい翻訳に前の下書きを残さない）
    #expect(presenter.events.contains(.endEditing))
  }

  @Test("TRN-18: 言い直すと、前の訳案のわかりやすくを消して「翻訳」のタブに戻す。失敗したら押し直すと送り直す")
  func simplifyResetsOnAdjust() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()

    coordinator.adjust(.morePolite)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.plain == nil)
    #expect(coordinator.content?.resultTab == .translation)

    sender.events = { _ in [.failed(.stream(.provider(.timeout)))] }
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.plain?.problem != nil)
    let sent = sender.requests.count
    sender.events = { Self.followUp($0) }
    coordinator.selectResultTab(.plain)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == sent + 1)
    #expect(coordinator.content?.plain?.isFinished == true)
  }

  /// 開いたままのストリームから、届いた内容をパネルが受け取るまで待つ
  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() {
      await Task.yield()
    }
  }

  @Test("TRN-06: チップで前の訳案を材料に1回だけ送り、届き終わるまで前の訳案から置き換えられる")
  func adjustKeepsPreviousCandidates() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    // 言い直しは途中まで届いたところで止めておく
    sender.keepsOpen = true
    sender.events = { request in Array(Self.followUp(request).prefix(1)) }

    coordinator.adjust(.morePolite)
    await waitUntil { coordinator.content?.adjustment?.candidates.isEmpty == false }

    #expect(sender.requests.count == 2)
    #expect(
      sender.requests.last?.kind
        == .adjust(previous: [Self.natural, Self.polite], adjustment: .morePolite))
    #expect(sender.requests.last?.tones == [.natural, .polite])
    // 言い直している間も前の訳案を出し、そこから置き換えられる
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
    #expect(coordinator.content?.adjustment?.candidates == [Self.politer])
    #expect(coordinator.content?.applicableCandidate == Self.natural)
    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    #expect(field.value == "Hello. ありがとう。")

    // 終わりの知らせがないまま閉じたら、言い直せなかったと出す（前の訳案は残す）
    sender.openStream?.finish()
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.adjustment?.problem == .failed)
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
  }

  @Test("TRN-06: 言い直しが届き終わったら訳案を差し替え、同じトーンでも置き換えられるようにする")
  func adjustReplacesCandidates() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    _ = await coordinator.replace()
    #expect(coordinator.content?.replacedTone == .natural)

    coordinator.adjust(.morePolite)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.candidates == [Self.politer, Self.politest])
    #expect(coordinator.content?.note == "言い直し")
    #expect(coordinator.content?.adjustment == nil)
    #expect(coordinator.content?.replacedTone == nil)
    #expect(coordinator.content?.selectedTone == .natural)
    #expect(coordinator.canUndo)
  }

  @Test("TRN-06: 置き換えの読み戻しを待つ間に戻し訳を始めても、置き換えた訳案を置き換え済みにする")
  func backTranslationDuringReplaceKeepsReplacedTone() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    // AX の書き込みが反映されず、貼り付けの後の待ちの間に入力欄が置き換わる
    field.axBehavior = .ignored
    clock.onSleep = { [field] in
      field.value = "Hello. ありがとう。"
      coordinator.toggleBackTranslation(.polite)
    }

    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))
    await coordinator.waitForTranslation()

    #expect(sender.requests.last?.kind == .backTranslate(Self.polite))
    #expect(coordinator.content?.replacedTone == .natural)
    #expect(await coordinator.replace() == .noCandidate)
  }

  @Test("TRN-06: 置き換えの読み戻しを待つ間に言い直しが届き終わったら、新しい訳案を置き換え済みにしない")
  func adjustDuringReplaceDoesNotMarkNewCandidates() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator, closesAfterReplace: false)
    field.axBehavior = .ignored
    clock.onSleep = { [field] in
      field.value = "Hello. ありがとう。"
      coordinator.adjust(.morePolite)
      await coordinator.waitForTranslation()
    }

    #expect(await coordinator.replace() == .replaced(.verified(.accessibility)))

    #expect(coordinator.content?.candidates == [Self.politer, Self.politest])
    #expect(coordinator.content?.replacedTone == nil)
  }

  @Test("TRN-07: 言い直しに失敗しても前の訳案を残し、自動で送り直さない。チップを押し直すと1回送る")
  func adjustFailureKeepsPrevious() async {
    let coordinator = coordinator()
    await translated(coordinator)
    sender.events = { _ in [.failed(.stream(.provider(.timeout)))] }

    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 2)
    #expect(coordinator.content?.adjustment?.problem == .failed)
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
    #expect(coordinator.content?.applicableCandidate == Self.natural)

    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 3)
  }

  @Test("TRN-07: 言い直し・戻し訳も送るたびに機密の判定と同意を確かめ、同意がなければ送らない")
  func followUpChecksEachTime() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(sender.decisions.count == 1)
    sender.unavailable = .consentNotGranted

    coordinator.adjust(.moreCasual)
    await coordinator.waitForTranslation()
    #expect(sender.decisions.count == 2)
    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.adjustment?.problem == .consentNotGranted)

    coordinator.toggleBackTranslation(.natural)
    await coordinator.waitForTranslation()
    #expect(sender.decisions.count == 3)
    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.backTranslation?.problem == .consentNotGranted)
  }

  @Test("TRN-06: 戻し訳を1回送って出し、もう一度押すと隠す")
  func backTranslation() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)

    coordinator.toggleBackTranslation(.polite)
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.kind == .backTranslate(Self.polite))
    #expect(coordinator.content?.backTranslation?.tone == .polite)
    #expect(coordinator.content?.backTranslation?.text == "Thanks.")
    #expect(coordinator.content?.backTranslation?.isFinished == true)
    // 戻し訳は訳案を変えない
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])

    coordinator.toggleBackTranslation(.polite)
    #expect(coordinator.content?.backTranslation == nil)
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-06: 戻し訳が空なら、取得できなかったと出す")
  func emptyBackTranslation() async {
    let coordinator = coordinator()
    await translated(coordinator)
    sender.events = { _ in
      [.finished(TranslationResult(candidates: [], note: nil, backTranslation: " ", usage: nil))]
    }

    coordinator.toggleBackTranslation(.natural)
    await coordinator.waitForTranslation()

    #expect(coordinator.content?.backTranslation?.problem == .failed)
  }

  @Test("TRN-07: 送っている間は、チップ・戻し訳を押しても重ねて送らない。戻し訳を隠すと送信を止める")
  func noOverlappingSends() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    // 戻し訳は途中まで届いたところで止めておく
    sender.keepsOpen = true
    sender.events = { request in Array(Self.followUp(request).prefix(1)) }

    coordinator.toggleBackTranslation(.natural)
    await waitUntil { coordinator.content?.backTranslation?.text != nil }
    #expect(coordinator.content?.canFollowUp == false)
    coordinator.adjust(.shorter)
    coordinator.toggleBackTranslation(.polite)
    #expect(sender.requests.count == 2)
    #expect(coordinator.content?.adjustment == nil)

    coordinator.toggleBackTranslation(.natural)
    #expect(coordinator.content?.backTranslation == nil)
    #expect(coordinator.content?.canFollowUp == true)
    // 止めた送信の続きが届いても出さない
    sender.openStream?.yield(
      .finished(TranslationResult(candidates: [], note: nil, backTranslation: "x", usage: nil)))
    sender.openStream?.finish()
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.backTranslation == nil)
  }

  @Test("TRN-06: 訳す先を切り替えると、言い直しと戻し訳を消して同じ原文で訳し直す")
  func chooseTargetClearsFollowUps() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.toggleBackTranslation(.natural)
    await coordinator.waitForTranslation()

    coordinator.chooseTarget(.korean)
    #expect(coordinator.content?.backTranslation == nil)
    #expect(coordinator.content?.adjustment == nil)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.kind == .translate)
    #expect(sender.requests.last?.targetLanguage == .korean)
    #expect(sender.requests.last?.source == "Thanks.")
  }

  // MARK: 状況（@）

  @Test("TRN-06, CTX-03: @ で状況を決めると、同じ原文に状況を添えて1回だけ訳し直し、直近の状況に保存する")
  func applySituationRetranslates() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(sender.requests.first?.situation == nil)

    #expect(coordinator.applySituation("  上司あて \n"))
    #expect(coordinator.content?.situation == "上司あて")
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.kind == .translate)
    #expect(sender.requests.last?.source == "Thanks.")
    #expect(sender.requests.last?.situation == "上司あて")
    #expect(sender.rememberedSituations == ["上司あて"])
    #expect(coordinator.content?.recentSituations == ["上司あて"])
    #expect(coordinator.content?.phase == .finished)
  }

  @Test("TRN-06: 状況は言い直しに添え、戻し訳には添えない。外すと状況なしで1回訳し直す")
  func situationFollowUpsAndClear() async {
    sender.events = { Self.followUp($0) }
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.applySituation("取引先へのメール")
    await coordinator.waitForTranslation()

    coordinator.adjust(.shorter)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.situation == "取引先へのメール")
    coordinator.toggleBackTranslation(Self.politer.tone)
    await coordinator.waitForTranslation()
    #expect(sender.requests.last?.kind == .backTranslate(Self.politer))
    #expect(sender.requests.last?.situation == nil)
    #expect(sender.requests.count == 4)

    coordinator.clearSituation()
    #expect(coordinator.content?.situation == nil)
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 5)
    #expect(sender.requests.last?.kind == .translate)
    #expect(sender.requests.last?.situation == nil)
    // 状況がないときに外しても送らない
    coordinator.clearSituation()
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 5)
  }

  @Test("TRN-07: 送っている途中に状況を決めると、前の送信を止めて1回だけ送り直し、前の送信の続きは出さない")
  func applySituationWhileTranslating() async {
    sender.keepsOpen = true
    sender.events = { request in Array(Self.answer(for: request).prefix(1)) }
    let coordinator = coordinator()
    #expect(coordinator.begin() == nil)
    await waitUntil { coordinator.content?.candidates.isEmpty == false }
    let stale = sender.openStream

    sender.keepsOpen = false
    sender.events = { Self.answer(for: $0) }
    coordinator.applySituation("上司あて")
    stale?.yield(
      .finished(
        TranslationResult(
          candidates: [TranslationCandidate(tone: .natural, text: "古い")], note: nil,
          backTranslation: nil, usage: nil)))
    stale?.finish()
    await coordinator.waitForTranslation()

    #expect(sender.requests.count == 2)
    #expect(sender.requests.last?.situation == "上司あて")
    #expect(coordinator.content?.candidates == [Self.natural, Self.polite])
    #expect(coordinator.content?.phase == .finished)
  }

  @Test("TRN-09: 保存する状況と送る状況の文字数の上限は同じ")
  func situationLimitsMatch() {
    #expect(
      TranslationPreferences.maxSituationCharacters == TranslationLimits.maxSituationCharacters)
  }

  @Test("TRN-06: 空白だけの状況を決めると状況を外す。状況がなければ送らない")
  func blankSituationClears() async {
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.applySituation(" "))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 1)

    coordinator.applySituation("友人あて")
    await coordinator.waitForTranslation()
    #expect(coordinator.applySituation("\n"))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 3)
    #expect(sender.requests.last?.situation == nil)
    #expect(sender.rememberedSituations == ["友人あて"])
  }

  @Test("TRN-09: 200文字を超える状況は送らず保存もしない。200文字までは送る")
  func situationTooLong() async {
    let coordinator = coordinator()
    await translated(coordinator)

    #expect(!coordinator.applySituation(String(repeating: "あ", count: 201)))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 1)
    #expect(sender.rememberedSituations.isEmpty)
    #expect(coordinator.content?.situation == nil)
    #expect(coordinator.content?.phase == .finished)

    #expect(coordinator.applySituation(String(repeating: "あ", count: 200)))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-06, 7章: 開始時の前面アプリが除外アプリになっていたら、状況を保存せず、送らない")
  func situationNotRememberedForExcludedApp() async {
    let policy = PolicyBox()
    let coordinator = coordinator(sensitivePolicy: { policy.value })
    await translated(coordinator)
    policy.value = SensitiveInputPolicy(excludedApps: [Self.app])

    #expect(coordinator.applySituation("上司あて"))
    await coordinator.waitForTranslation()

    #expect(sender.rememberedSituations.isEmpty)
    #expect(coordinator.content?.recentSituations.isEmpty == true)
    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.phase == .problem(.sensitiveInput))
  }

  @Test("TRN-14, 7章: 選んだ文を原文のカードで直して訳し直すときも、元のアプリで判定し直し、除外になっていれば送らない")
  func editedSourceJudgedByOriginalApp() async {
    let policy = PolicyBox()
    let coordinator = coordinator(sensitivePolicy: { policy.value })
    await translated(coordinator)
    policy.value = SensitiveInputPolicy(excludedApps: [Self.app])
    // 送るときの前面は、除外していない別のアプリ
    inspector.targets = [
      FocusedInsertionTarget(
        id: InsertionTargetID(rawValue: "other"), app: "com.example.other", secureField: .off)
    ]

    #expect(coordinator.translateEditedSource("Thanks so much."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.phase == .problem(.sensitiveInput))

    // 下の入力欄に打った文は、今の前面で判定するので送る
    #expect(coordinator.translateTyped("Thanks so much."))
    await coordinator.waitForTranslation()
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-07, AC-06: 状況を決めたときも、送るたびに同意を確かめ、同意がなければ送らない")
  func situationChecksConsent() async {
    let coordinator = coordinator()
    await translated(coordinator)
    sender.unavailable = .consentNotGranted

    coordinator.applySituation("上司あて")
    await coordinator.waitForTranslation()

    #expect(sender.decisions.count == 2)
    #expect(sender.requests.count == 1)
    #expect(coordinator.content?.phase == .problem(.consentNotGranted))
  }

  @Test("TRN-06: 開くと直近の状況を候補に出し、次の翻訳には決めた状況を引き継がない")
  func situationIsPerPanel() async {
    sender.storedPreferences.recentSituations = ["同僚あて"]
    let coordinator = coordinator()
    await translated(coordinator)
    #expect(coordinator.content?.recentSituations == ["同僚あて"])
    coordinator.applySituation("上司あて")
    await coordinator.waitForTranslation()
    coordinator.close()

    await translated(coordinator)
    #expect(coordinator.content?.situation == nil)
    #expect(coordinator.content?.recentSituations == ["上司あて", "同僚あて"])
    #expect(sender.requests.last?.situation == nil)
  }

  @Test("TRN-06: パネルを開いたまま直近の状況が消されたら、読み直すと候補から消え、決めた状況は残す")
  func refreshRecentSituations() async {
    sender.storedPreferences.recentSituations = ["同僚あて"]
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.applySituation("上司あて")
    await coordinator.waitForTranslation()
    #expect(coordinator.content?.recentSituations == ["上司あて", "同僚あて"])

    // 設定画面で消した
    sender.storedPreferences.recentSituations = []
    coordinator.refreshRecentSituations()

    #expect(coordinator.content?.recentSituations.isEmpty == true)
    #expect(coordinator.content?.situation == "上司あて")
    #expect(presenter.panels.last?.recentSituations.isEmpty == true)
    #expect(sender.requests.count == 2)
  }

  @Test("TRN-11: パネルの内容の文字列表現に、状況と直近の状況の本文を出さない")
  func situationIsRedacted() async {
    sender.storedPreferences.recentSituations = ["社外秘の取引先"]
    let coordinator = coordinator()
    await translated(coordinator)
    coordinator.applySituation("極秘の相手")
    guard let content = coordinator.content else {
      Issue.record("パネルが開いていない")
      return
    }
    for text in [
      String(describing: content), String(reflecting: content),
      Mirror(reflecting: content).children.map { "\($0.value)" }.joined(),
    ] {
      #expect(!text.contains("極秘"))
      #expect(!text.contains("社外秘"))
    }
  }

  // MARK: 閉じる

  @Test("#441: 閉じると送信を止め、後から届いた訳案は出さない。元に戻せる置き換えは残す")
  func closeStopsTranslation() async {
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }
    #expect(coordinator.begin() == nil)
    coordinator.close()
    let shown = presenter.panels.count
    await coordinator.waitForTranslation()

    #expect(presenter.panels.count == shown)
    #expect(presenter.dismissed)
    #expect(finished == 1)
    coordinator.close()
    #expect(finished == 1)
  }

  @Test("#441・TRN-14: 開いたまま始め直して何も選んでいなければ、前の翻訳を外して空のウィンドウにする")
  func restartWithoutSelection() async {
    let coordinator = coordinator()
    var finished = 0
    coordinator.onFinish = { finished += 1 }
    await translated(coordinator)
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)

    #expect(coordinator.begin() == .noSelection)
    #expect(presenter.dismissed)
    #expect(coordinator.isOpen)
    #expect(coordinator.content == nil)
    #expect(presenter.emptyCount == 1)
    #expect(finished == 0)
  }

  @Test("TRN-11: パネルの内容の文字列表現に、原文・訳案を出さない")
  func contentDescriptionHidesText() async {
    await translated(coordinator())
    let content = presenter.panels.last
    let text = "\(String(describing: content))\(String(reflecting: content))"
    #expect(!text.contains("Thanks"))
    #expect(!text.contains("ありがとう"))
  }
}

/// 翻訳の開始と調停（TRN-01, #441）
@MainActor
struct TranslationControllerTests {
  private let gate = StubEditModeSessionGate()
  private let presenter = StubTranslationPresenter()
  private let sender = StubTranslationRequestSender()
  private let field = FakeTextField(
    value: "Hello. Thanks.", selection: FieldSnapshot.Selection(location: 7, length: 7))
  private let target = InsertionTargetID(rawValue: "translated")

  private func controller(
    arbiter: PanelFeatureArbiter, secureField: SensitiveSignal = .off
  ) -> TranslationController {
    let log = InsertionLog()
    let coordinator = TranslationCoordinator(
      inspector: StubInspector(
        targets: [
          FocusedInsertionTarget(id: target, app: "com.example.chat", secureField: secureField)
        ],
        recorded: target),
      field: StubEditField(field: field, target: target, log: log),
      permissions: StubPermissions(), clock: StubClock(log: log),
      detector: StubLanguageDetector(.language(.english)), presenter: presenter, sender: sender,
      speaker: StubTranslationSpeaker())
    return TranslationController(coordinator: coordinator, arbiter: arbiter, presenter: presenter)
  }

  @Test("TRN-01: 録音・Edit Mode の進行中は始めず、通知だけ出す")
  func sessionBusy() {
    gate.isIdle = false
    let controller = controller(arbiter: PanelFeatureArbiter(gate: gate))

    controller.begin()

    #expect(presenter.notices == [.sessionInProgress])
    #expect(!controller.isOpen)
    #expect(presenter.panels.isEmpty)
  }

  @Test("TRN-01: 気軽に聞くのパネルを開いている間は始めない")
  func askOpen() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    #expect(arbiter.begin(.ask) == nil)
    let controller = controller(arbiter: arbiter)

    controller.begin()

    #expect(presenter.notices == [.otherPanelOpen])
    #expect(!controller.isOpen)
  }

  @Test("TRN-01: 始めると録音を止めたままにし、閉じると録音を再開する。開いている間にもう一度押すと閉じる")
  func togglesAndReleasesArbiter() async {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.toggle()
    #expect(controller.isOpen)
    #expect(arbiter.active == .translation)
    #expect(gate.resumeCount == 0)

    controller.toggle()
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
    #expect(gate.resumeCount == 1)
  }

  @Test("TRN-01, TRN-14: 後ろへ下がっている間に押すと、選んでいなければ閉じずに最前面に戻すだけ。次に押すと閉じる")
  func toggleBringsLoweredPanelToFront() async {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)
    controller.toggle()
    let panelsBefore = presenter.panels.count

    field.selection = FieldSnapshot.Selection(location: 7, length: 0)
    presenter.panelLowered = true
    controller.toggle()
    #expect(controller.isOpen)
    #expect(presenter.events.last == .bringToFront)
    #expect(presenter.notices.isEmpty)
    #expect(presenter.panels.count == panelsBefore)
    #expect(arbiter.active == .translation)

    controller.toggle()
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
  }

  @Test("TRN-14: 後ろへ下がった空のウィンドウがあっても、押すと前面のアプリで選んだ文をそのウィンドウで訳し、最前面に戻す")
  func toggleTranslatesSelectionIntoLoweredWindow() async {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)
    controller.openWindow()
    #expect(presenter.emptyCount == 1)

    presenter.panelLowered = true
    controller.toggle()

    #expect(controller.isOpen)
    #expect(!presenter.dismissed)
    #expect(presenter.panels.last?.source == "Thanks.")
    #expect(presenter.panels.last?.canReplace == true)
    #expect(presenter.events.last == .bringToFront)
    #expect(arbiter.active == .translation)
  }

  @Test("TRN-14: 後ろへ下がったウィンドウで、読まない入力先（パスワード欄など）なら、中身は変えずに最前面に戻して理由を出す")
  func toggleNoticesUnreadableInLoweredWindow() async {
    // 開いたときは選択を読まないため、読まない入力先（パスワード欄）でも空のウィンドウは開ける
    let controller = controller(arbiter: PanelFeatureArbiter(gate: gate), secureField: .on)
    controller.openWindow()

    presenter.panelLowered = true
    controller.toggle()

    #expect(controller.isOpen)
    #expect(presenter.panels.isEmpty)
    #expect(presenter.notices.count == 1)
    if case .couldNotStart(.sensitiveInput) = presenter.notices.first {
    } else {
      Issue.record("読まない入力先の理由を出していない: \(presenter.notices)")
    }
    #expect(presenter.events.contains(.bringToFront))
  }

  @Test("TRN-04: 置き換えて閉じたら調停を終え、メニューの元に戻すを出す。元に戻したら消す")
  func replaceAndUndoRefreshState() async {
    sender.events = { _ in
      [
        .finished(
          TranslationResult(
            candidates: [TranslationCandidate(tone: .natural, text: "ありがとう。")], note: nil,
            backTranslation: nil, usage: nil))
      ]
    }
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.begin()
    await controller.coordinator.waitForTranslation()
    await controller.replace()

    #expect(field.value == "Hello. ありがとう。")
    #expect(!controller.isOpen)
    #expect(controller.canUndo)
    #expect(arbiter.active == nil)

    // 何も選ばずに空のウィンドウを開いて閉じても、直前の置き換えは元に戻せる（TRN-14）
    let selection = field.selection
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    controller.toggle()
    controller.toggle()
    field.selection = selection
    #expect(controller.canUndo)

    await controller.undo()

    #expect(field.value == "Hello. Thanks.")
    #expect(!controller.canUndo)
  }

  @Test("TRN-14: 何も選ばずにショートカットを押すと空のウィンドウを開き、閉じるまで調停を続ける。もう一度押すと閉じる")
  func shortcutWithoutSelectionOpensEmptyWindow() {
    field.selection = FieldSnapshot.Selection(location: 0, length: 0)
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter)

    controller.toggle()
    #expect(controller.isOpen)
    #expect(presenter.emptyCount == 1)
    #expect(arbiter.active == .translation)

    controller.toggle()
    #expect(!controller.isOpen)
    #expect(arbiter.active == nil)
    #expect(gate.resumeCount == 1)
  }

  @Test("TRN-02: 選択を読めずに終えたら、調停も終える")
  func releasesWhenCannotStart() {
    let arbiter = PanelFeatureArbiter(gate: gate)
    let controller = controller(arbiter: arbiter, secureField: .on)

    controller.begin()

    #expect(presenter.notices == [.couldNotStart(.sensitiveInput([.secureField]))])
    #expect(arbiter.active == nil)
    #expect(presenter.emptyCount == 0)
    #expect(gate.resumeCount == 1)
    #expect(!controller.isOpen)
  }
}

/// テストの途中で機密入力の判定を変えるための箱
@MainActor
private final class PolicyBox {
  var value = SensitiveInputPolicy()
}
