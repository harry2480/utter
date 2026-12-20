import UtterAI
import UtterCore
import UtterText

/// `EditModeCoordinator.submit(instruction:)` の結果。本文は含めない。
enum EditSubmitResult: Hashable, Sendable {
  /// 編集案を差分プレビューに表示した
  case proposed
  /// 編集案を得られなかった。選択範囲は変えず、同じ選択で音声指示をやり直せる
  case notEdited(EditFailureReason)
  /// アプリ側の条件（API キー・予算など）がそろわず、送らなかった。選択範囲は変えない
  case notSent(EditSendUnavailableReason)
  /// 進行中の Edit がない（始めていない・確定済み・キャンセル済み）
  case noActiveEdit
  /// 前の音声指示の応答を待っている
  case busy
  /// 応答を待つ間にキャンセル・やり直しされた。応答は捨てた
  case superseded
}

/// `EditModeCoordinator.commit()` の結果。
enum EditCommitResult: Hashable, Sendable {
  /// 選択範囲を置き換えた（`.verified` / `.unconfirmed(.accessibility)`）。成功不明でも再試行しない（INS-05）
  case replaced(InsertionResult)
  /// 置き換えず、編集案をコピーできるパネルへ退避した
  case fallback(EditFallbackCause)
  /// 確認中の編集案がない
  case noProposal
}

/// `EditModeCoordinator.undo()` の結果。
enum EditUndoResult: Hashable, Sendable {
  /// 元のテキストへ書き戻した（`.verified` / `.unconfirmed(.accessibility)`）
  case restored(InsertionResult)
  /// すでに元のテキストに戻っていた（アプリの ⌘Z など）。何もしていない
  case alreadyRestored
  /// 書き戻さず、元のテキストをコピーできるパネルへ退避した
  case fallback(EditFallbackCause)
  /// 元に戻せる Edit がない
  case nothingToUndo
}

/// Edit Mode のアプリ側の流れ（AC-14, 2.2節）。
///
/// 選択範囲の取得 → 音声指示 → 送信（`EditRequestSending`。本番は `EditRouter` で Claude へ）→ `EditSession` の差分プレビュー
/// → 確定で置き換え／キャンセル → 元に戻す、を進める。録音・STT と、録音のセッションとの調停は `EditModeController` が行う。
/// 選択範囲の読み取り・機密の判定・置き換えと読み戻し・元に戻す前の確認は、翻訳と共通の `SelectionReplacer`（#437）が行う。
/// - 選択テキストは、フォーカス中の入力欄の `kAXSelectedTextAttribute` と、値・選択範囲から切り出した文字列が一致する場合だけ使う。
///   置き換えの読み戻しと元に戻す前の確認に値と範囲が要るため、読めない入力欄では始めない
/// - 送信の前に `EditSession.cloudTransmission(to:consent:)` で、送信先への選択テキストの送信の同意（`editSelection`）を
///   最新の同意状態で確かめる。送信側（`EditRouter`）も送る直前に同じ同意を確かめる（AC-06）
/// - 確定時は、録音開始時と同じ要素の同じ範囲に元の選択テキストが残っていることを確かめてから `kAXSelectedTextAttribute` に書き込み、
///   読み戻す。範囲の文字列が変わっていた・書き込めなかった・変化がなかった場合は、編集案をコピーできるパネルへ退避する
/// - 元に戻すときは、該当範囲が確定したテキストのままなら元の選択テキストへ書き戻す。書き換えられていれば上書きせず、元のテキストを退避する
/// - パスワード欄・セキュア入力・機密アプリ・除外アプリでは、選択範囲を読まず、書き込まない（7章）。
///   音声指示の送信の直前にも、選択範囲を読んだ入力欄と開始時の前面アプリで判定し直し、機密入力なら送らない（AC-12）
/// - 選択テキスト・音声指示・編集案をログに出さない
@MainActor
final class EditModeCoordinator {
  /// 進行中の Edit。選択範囲と、それを読んだ入力欄
  private struct ActiveEdit {
    var session: EditSession
    let selection: CapturedSelection
    let generation: Int
  }

  /// 確定して、元に戻せる Edit
  private struct CommittedEdit {
    var session: EditSession
    let replaced: ReplacedSelection
  }

  private let selection: SelectionReplacer
  private let presenter: any EditModePresenting
  private let sender: any EditRequestSending

  private var active: ActiveEdit?
  private var committed: CommittedEdit?
  private var generation = 0
  /// 応答を待っている Edit の世代。キャンセル・やり直しの後の Edit は待たせない
  private var requestingGeneration: Int?

  /// - Parameters:
  ///   - sender: 選択テキストと音声指示の送信。同意・機密入力・予算の確認を含む
  ///   - sensitivePolicy: 機密入力の判定。利用者の除外アプリを反映するため、判定のたびに呼ぶ（7章, AC-12）
  init(
    inspector: any InsertionTargetInspector,
    field: any EditFieldAccess,
    permissions: any InsertionPermissions,
    presenter: any EditModePresenting,
    clock: any InsertionClock,
    sender: any EditRequestSending,
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    timing: InsertionTiming = InsertionTiming()
  ) {
    selection = SelectionReplacer(
      inspector: inspector, field: field, permissions: permissions, clock: clock,
      sensitivePolicy: sensitivePolicy, timing: timing)
    self.presenter = presenter
    self.sender = sender
  }

  /// `EditRouter` へ直接送る。テストと、設定を読まない組み立てに使う
  ///
  /// - Parameters:
  ///   - consent: 最新の同意状態を返す。送信の前と、`EditRouter` が予約を待った後の確認で呼ぶ（#347）
  ///   - budget: 予算上限の設定（AI-04, AI-05）。未設定なら `nil`
  ///   - dictionaryTerms: 表記を保つ辞書語
  convenience init(
    inspector: any InsertionTargetInspector,
    field: any EditFieldAccess,
    permissions: any InsertionPermissions,
    presenter: any EditModePresenting,
    clock: any InsertionClock,
    router: EditRouter,
    consent: @escaping @Sendable () -> ConsentState,
    budget: @escaping @MainActor () -> RefinementBudget? = { nil },
    dictionaryTerms: @escaping @MainActor () -> [String] = { [] },
    sensitivePolicy: SensitiveInputPolicy = SensitiveInputPolicy(),
    timing: InsertionTiming = InsertionTiming()
  ) {
    self.init(
      inspector: inspector, field: field, permissions: permissions, presenter: presenter,
      clock: clock,
      sender: RouterEditSender(
        router: router, consent: consent, budget: budget, dictionaryTerms: dictionaryTerms),
      sensitivePolicy: { sensitivePolicy }, timing: timing)
  }

  /// 音声指示を受け付けている（または応答を待っている・差分を確認している）Edit があるか
  var hasActiveEdit: Bool { active != nil }

  /// 確認中の編集案（差分プレビュー）があるか
  var hasProposal: Bool {
    guard let active, case .reviewing = active.session.state else { return false }
    return true
  }

  /// 元に戻せる Edit があるか
  var canUndo: Bool { committed != nil }

  // MARK: - 開始

  /// フォーカス中の入力欄の選択テキストで Edit を始める。始められなければ通知して理由を返す。
  ///
  /// 進行中の Edit があればキャンセルし、確認中の差分プレビューを閉じる。元に戻せる Edit は手放す
  /// （元に戻せるのは直前に確定した1件だけ）。
  @discardableResult
  func begin() -> EditStartFailure? {
    discardActive()
    committed = nil
    // 読み戻しを待っている確定が、終わってから古い Edit を元に戻せる Edit として残さないようにする
    generation += 1
    if let failure = startEdit() {
      AppLog.editMode.notice("Edit Mode を始められませんでした: 理由=\(AppLog.label(failure), privacy: .public)")
      presenter.showNotice(.couldNotStart(failure))
      return failure
    }
    return nil
  }

  private func startEdit() -> EditStartFailure? {
    let captured: CapturedSelection
    switch selection.capture() {
    case .success(let value): captured = value
    case .failure(let failure): return failure
    }
    guard let session = try? EditSession(selection: captured.text) else { return .noSelection }

    active = ActiveEdit(session: session, selection: captured, generation: generation)
    return nil
  }

  // MARK: - 音声指示

  /// 音声指示（STT テキスト）で編集案を求め、差分プレビューに表示する。
  ///
  /// 確認中に呼ぶと、同じ選択テキストに対する新しい音声指示として編集案を置き換える。
  /// 編集案を得られなければ通知し、選択範囲は変えない。
  @discardableResult
  func submit(instruction: String) async -> EditSubmitResult {
    guard let edit = active else { return .noActiveEdit }
    guard requestingGeneration != edit.generation else { return .busy }

    let transmission: EditSelectionTransmission
    do {
      transmission = try edit.session.cloudTransmission(
        to: sender.destination, consent: sender.currentConsent())
    } catch .transmissionNotConsented {
      return notEdited(.consentNotGranted)
    } catch {
      return .noActiveEdit
    }

    requestingGeneration = edit.generation
    defer {
      if requestingGeneration == edit.generation { requestingGeneration = nil }
    }
    let terms = await sender.dictionaryTerms()
    // 辞書を読む間にキャンセル・やり直しされていたら送らない
    guard active?.generation == edit.generation else { return .superseded }
    let request = EditRequest(transmission, instruction: instruction, dictionaryTerms: terms)
    AppLog.editMode.notice(
      "編集案を求めます: 指示=\(instruction.count, privacy: .public)文字 選択=\(edit.selection.text.count, privacy: .public)文字"
    )
    // 送る直前に、選択範囲を読んだ入力欄と開始時の前面アプリで判定し直す（AC-12）
    let target = edit.selection.target
    let app = edit.selection.app
    let sensitivity: @MainActor () -> SensitiveInputDecision = { [weak self] in
      // 判定できなければ送らない（7章）
      guard let self else { return SelectionReplacer.undeterminedDecision }
      return selection.sensitivity(of: target, app: app)
    }
    let result: EditSendResult
    do {
      result = try await sender.send(request, sensitivity: sensitivity)
    } catch {
      return .superseded
    }
    // 応答を待つ間にキャンセル・やり直しされていたら、古い Edit の編集案は表示しない
    guard var current = active, current.generation == edit.generation else { return .superseded }
    let outcome: EditOutcome
    switch result {
    case .unavailable(let reason):
      AppLog.editMode.notice("編集案を求めませんでした: 理由=\(AppLog.label(reason), privacy: .public)")
      presenter.showNotice(.notSent(reason))
      return .notSent(reason)
    case .outcome(let value):
      outcome = value
    }
    if let reason = outcome.failureReason {
      return notEdited(reason)
    }
    guard (try? current.session.propose(outcome)) == true,
      case .reviewing(let proposal) = current.session.state
    else { return .noActiveEdit }
    active = current
    AppLog.editMode.notice("編集案を受け取りました")
    presenter.showProposal(proposal)
    return .proposed
  }

  private func notEdited(_ reason: EditFailureReason) -> EditSubmitResult {
    AppLog.editMode.notice("編集案を得られませんでした: 理由=\(AppLog.label(reason), privacy: .public)")
    presenter.showNotice(.notEdited(reason))
    return .notEdited(reason)
  }

  // MARK: - キャンセル・確定

  /// 確定せずに終える。選択範囲は変えない。応答を待っている場合は、届いた編集案を捨てる。
  func cancel() {
    discardActive()
  }

  private func discardActive() {
    guard var edit = active else { return }
    try? edit.session.cancel()
    active = nil
    presenter.dismissProposal()
  }

  /// 確認中の編集案で確定し、選択範囲を置き換える。
  @discardableResult
  func commit() async -> EditCommitResult {
    guard var edit = active, case .reviewing = edit.session.state,
      let text = try? edit.session.commit()
    else { return .noProposal }
    active = nil
    presenter.dismissProposal()

    let captured = edit.selection
    switch await selection.replace(
      in: captured.target, app: captured.app, range: captured.range,
      expected: edit.session.selection, with: text)
    {
    case .success(let replacement):
      let result = replacement.result
      // 読み戻しを待つ間に次の Edit が始まっていたら、元に戻せる Edit にしない
      if generation == edit.generation {
        committed = CommittedEdit(
          session: edit.session,
          replaced: ReplacedSelection(
            captured, replacedWith: text, valueLengthBefore: replacement.valueLengthBefore))
      }
      presenter.showNotice(.replaced(verified: result == .verified(.accessibility)))
      return .replaced(result)
    case .failure(let cause):
      presenter.showFallback(text: text, cause: cause)
      return .fallback(cause)
    }
  }

  // MARK: - 元に戻す

  /// 直前に確定した Edit を元に戻す（Undo）。一度だけ行える。
  ///
  /// アプリの ⌘Z で戻せる入力欄では、すでに元のテキストに戻っていれば何もしない。
  @discardableResult
  func undo() async -> EditUndoResult {
    guard var edit = committed else { return .nothingToUndo }
    committed = nil
    let original = edit.session.selection

    // 書き込みの前に、該当範囲が確定したテキストのままか確かめる。戻っていれば何もしない
    switch selection.restorationCheck(of: edit.replaced) {
    case .alreadyRestored:
      presenter.showNotice(.alreadyRestored)
      return .alreadyRestored
    case .changed:
      return undoFallback(original, cause: .changedSinceCommit)
    case .stillReplaced:
      break
    }
    guard let restoration = try? edit.session.restore() else { return .nothingToUndo }

    switch await selection.restore(
      edit.replaced, expected: restoration.expectedText, with: restoration.replacement)
    {
    case .success(let replacement):
      let result = replacement.result
      presenter.showNotice(.restored(verified: result == .verified(.accessibility)))
      return .restored(result)
    case .failure(let cause):
      return undoFallback(original, cause: cause)
    }
  }

  private func undoFallback(_ original: String, cause: EditFallbackCause) -> EditUndoResult {
    presenter.showFallback(text: original, cause: cause)
    return .fallback(cause)
  }

  /// `value` の `range`（UTF-16 単位）の文字列（`SelectionReplacer.text(in:at:)`）
  static func text(in value: String, at range: FieldSnapshot.Selection) -> String? {
    SelectionReplacer.text(in: value, at: range)
  }
}

/// `EditRouter` へ直接送る送信部。同意・予算・辞書語は渡されたクロージャから読む。
///
/// 設定・API キーを読まないため、本番の結線（`EditModeRequestPipeline`）ではなく、テストと実機確認の組み立てに使う。
/// 同意のクロージャはそのまま `EditRouter` に渡し、予約を待った後の確認でも呼ばせる（#347）
@MainActor
final class RouterEditSender: EditRequestSending {
  private let router: EditRouter
  private let consent: @Sendable () -> ConsentState
  private let budget: @MainActor () -> RefinementBudget?
  private let terms: @MainActor () -> [String]

  init(
    router: EditRouter,
    consent: @escaping @Sendable () -> ConsentState,
    budget: @escaping @MainActor () -> RefinementBudget? = { nil },
    dictionaryTerms: @escaping @MainActor () -> [String] = { [] }
  ) {
    self.router = router
    self.consent = consent
    self.budget = budget
    terms = dictionaryTerms
  }

  var destination: CloudAIProviderKind { router.provider.destination }

  func currentConsent() -> ConsentState {
    consent()
  }

  func dictionaryTerms() async -> [String] {
    terms()
  }

  func send(
    _ request: EditRequest,
    sensitivity: @escaping @MainActor () -> SensitiveInputDecision
  ) async throws(CancellationError) -> EditSendResult {
    // 同意はクロージャのまま渡し、Router が予約を待った後の確認にも撤回を反映する（#347）。
    // 入力先はメインスレッドでしか読めないため、送る直前にここで判定した値を渡す。予約の間（BudgetGuard への
    // 1回の切り替え）の入力先の変化は、ここでの判定までしか反映しない
    let decision = sensitivity()
    let outcome = try await router.edit(
      request, consent: consent, budget: budget(), sensitivity: { decision })
    return .outcome(outcome)
  }
}
