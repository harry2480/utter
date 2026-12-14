import Foundation
import UtterAI
import UtterCore
import UtterPersistence

/// 気軽に聞くのアプリ側の流れ（2.9節 ASK-01・03〜08, #446）。
///
/// パネルを開く → 選択テキスト・クリップボードを添える（選んだときだけ）→ 質問を送る（`AskRequestSending`。本番は `AskRouter` で Claude へ）
/// → 回答を届いた順にパネルへ → 止める・コピー・挿入・続けて質問、を進める。
/// 録音のセッション・Edit Mode・翻訳との調停（`PanelFeatureArbiter`）とショートカットは、呼び出し側が行う。
/// - 開くときに前面（パスワード欄・機密アプリ・除外アプリ、判定できないときを含む）を判定し、該当すれば開かずに通知だけ出す（ASK-04）
/// - 開いた後も、選択テキスト・クリップボードを読む直前・スタイル区分を求める直前・送る前と送る直前に前面を判定し直し、
///   該当すれば読まず、送らず、理由を出す（すでに添えたものも送らない）
/// - 選択テキスト・クリップボードは、利用者が添えると選んだとき（ショートカットで開いたときの選択テキストを含む, ASK-11）だけ読む（ASK-03）
/// - 添えた文があるときだけ、よく使う質問（`AskQuickQuestion`）のボタンで、その質問を添えた文と一緒にすぐ送る（ASK-12）
/// - 送るのは打った質問・添えた文・この会話のやり取り・スタイル区分だけ。前面アプリの名前は画面に出すだけで送らない（CTX-03）
/// - 質問1回につき1回だけ送る。失敗しても自動で送り直さない（「もう一度」だけで送り直す, AI-04）
/// - 止めると届いた分を残す（ASK-05）。閉じると会話は終わり、次に開くと新しい会話になる（ASK-06）
/// - 挿入は、開いたときの入力欄があったときだけ出す。パネルを閉じてから既存の挿入部品で入れ、成功不明でも再試行しない（INS-05）
/// - 履歴は設定がオンのときだけ、回答が届き終わる・止めるたびに会話を保存し直す。送れなかったやり取りは残さない（ASK-08）
/// - 質問・回答・添えた文はログに出さない（ASK-10）
@MainActor
final class AskCoordinator {
  /// 開いている会話
  private struct ActiveConversation {
    /// 履歴に保存するときの会話の識別子。履歴から開き直すとその会話の識別子にする
    var id = UUID()
    var startedAt: Date
    /// 開いたときの前面の判定。履歴の保存に使う
    let startDecision: SensitiveInputDecision
    /// 開いたときの履歴の全削除の世代
    let historyGeneration: InputHistoryRemovalGate.Generation
    /// 開いたときの入力欄。回答の挿入先
    let recordedTarget: InsertionTargetID?
    var content: AskPanelContent
    /// 添えている選択テキストの読んだ入力欄・範囲（翻訳へ渡す, #447）。質問を送る・外す・開き直すと手放す
    var attachedSelection: CapturedSelection?
    let generation: Int
  }

  private let selection: SelectionReplacer
  /// 挿入先の記録と挿入（`inserter` と同じ入力欄の識別子）。選択の読み取りは記録し直して前の識別子を無効にするため、別のものにする
  private let insertionTarget: any InsertionTargetInspector
  private let presenter: any AskPresenting
  private let sender: any AskRequestSending
  private let history: any AskHistoryAccess
  private let appNaming: any AskAppNaming
  private let clipboard: any AskClipboardReading
  private let inserter: any AskInserting
  private let translationAvailability: @MainActor () -> AskTranslationAvailability
  private let now: () -> Date

  private var active: ActiveConversation?
  private var generation = 0
  /// 進行中の送信。止める・閉じるときに止める
  private var askTask: Task<Void, Never>?
  /// 進行中の送信の番号。古い送信の回答をパネルに出さない
  private var requestNumber = 0
  /// 履歴の保存（順に書く）
  private var historyWrite: Task<Void, Never>?
  /// 履歴の検索。新しい検索を始めたら前の結果は出さない
  private var historySearch: Task<Void, Never>?
  private var historySearchNumber = 0
  /// 消している途中の会話。一覧に出さず、開き直さない
  private var pendingRemovals: Set<UUID> = []
  /// 挿入の途中か。重ねて押されても二重に入れない
  private var isInserting = false

  /// パネルを閉じた（開けなかったときを含む）ときに1回呼ぶ。調停の終了に使う
  var onFinish: (() -> Void)?
  /// 添えた選択テキストで翻訳を始める（ASK-09, #447）。聞くパネルを閉じ、`onFinish` を呼んだ後に呼ぶ
  var onTranslate: ((TranslationHandoff) -> Void)?

  /// - Parameter sensitivePolicy: 機密入力の判定。利用者の除外アプリを反映するため、判定のたびに呼ぶ（7章）
  /// - Parameters:
  ///   - inspector: 選択テキストの読み取りと前面の判定に使う
  ///   - insertionTarget: 開いたときの入力欄の記録に使う。`inserter` が入力欄を確かめるのと同じものを渡す
  ///   - translationAvailability: 添えた選択テキストを翻訳へ渡せるか（翻訳のオン・オフと翻訳の同意, ASK-09）。画面を出すたびに呼ぶ
  init(
    inspector: any InsertionTargetInspector,
    insertionTarget: any InsertionTargetInspector,
    field: any SelectionFieldAccess,
    permissions: any InsertionPermissions,
    clock: any InsertionClock,
    presenter: any AskPresenting,
    sender: any AskRequestSending,
    history: any AskHistoryAccess,
    appNaming: any AskAppNaming,
    clipboard: any AskClipboardReading,
    inserter: any AskInserting,
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    translationAvailability: @escaping @MainActor () -> AskTranslationAvailability = { .disabled },
    now: @escaping () -> Date = { Date() }
  ) {
    self.insertionTarget = insertionTarget
    selection = SelectionReplacer(
      inspector: inspector, field: field, permissions: permissions, clock: clock,
      sensitivePolicy: sensitivePolicy)
    self.presenter = presenter
    self.sender = sender
    self.history = history
    self.appNaming = appNaming
    self.clipboard = clipboard
    self.inserter = inserter
    self.translationAvailability = translationAvailability
    self.now = now
  }

  /// パネルを開いているか
  var isOpen: Bool { active != nil }

  /// パネルの今の内容。開いていなければ `nil`
  var content: AskPanelContent? { active?.content }

  /// 添えている選択テキスト（翻訳へ渡す, #447）。添えていなければ `nil`
  var attachedSelection: CapturedSelection? { active?.attachedSelection }

  // MARK: - 開く

  /// パネルを開く。前面が機密入力なら開かずに通知して理由を返す（`onFinish` も呼ぶ）。開いていればそのまま出す
  /// - Parameter attachingSelection: 開いたときに前面のアプリの選択テキストを添えるか。ショートカットで開くとき
  ///   （`AskController`）は `true`（ASK-11）。選択がない・読めないときは理由を出さない。機密入力の判定は読む直前にも行う
  @discardableResult
  func begin(attachingSelection: Bool = false) -> AskNotice? {
    if let active {
      presenter.showPanel(active.content)
      return nil
    }
    // 記録するたびに入力欄の識別子が振られるため、記録してから同じものでフォーカス中の入力欄を読んで比べる
    // （`SelectionReplacer.capture()` と同じ順）。記録は入力欄を覚えるだけで、中身は読まない
    let recorded = insertionTarget.recordTarget()
    let insertionFocus = insertionTarget.focusedTarget()
    let (focused, decision) = selection.currentFocus()
    guard decision.allowsCloudTransmission else {
      presenter.showNotice(.sensitiveInput)
      onFinish?()
      return .sensitiveInput
    }
    generation += 1
    var content = AskPanelContent()
    content.appName = focused?.app.flatMap(appNaming.displayName(forApp:))
    content.canInsert = recorded != nil && recorded == insertionFocus?.id
    content.historyEnabled = history.isEnabled
    active = ActiveConversation(
      startedAt: now(), startDecision: decision, historyGeneration: history.currentGeneration(),
      recordedTarget: recorded, content: content, generation: generation)
    if attachingSelection {
      // 自動で添えるときは、選択がない・読めないことを理由として出さない
      attachSelection(quietly: true)
    }
    if let active { update(active) }
    return nil
  }

  // MARK: - 添える

  /// 前面のアプリの選択テキストを添える（ASK-03）。読む直前に前面を判定し、該当すれば読まない（ASK-04）。
  /// すでに添えた選択テキストは置き換える
  func attachSelection() {
    attachSelection(quietly: false)
  }

  private func attachSelection(quietly: Bool) {
    guard var conversation = active, !conversation.content.isAnswering else { return }
    conversation.content.attachmentProblem = nil
    switch selection.capture() {
    case .failure(.selectionUnreadable), .failure(.targetMissing):
      // 値や選択範囲を読めない場所（Web ページ・読み取り専用の文書など）では、選択中のテキストだけを読んで添える。
      // 置き換えに使う範囲が分からないため、翻訳へは渡さない（ASK-09）
      conversation.attachedSelection = nil
      switch selection.readSelectedText() {
      case .success(let captured):
        let others = conversation.content.attachments.filter { $0.kind != .selection }
        let attachment = AskAttachment(kind: .selection, text: captured.text)
        if Self.attachmentLength(others + [attachment]) > AskLimits.maxAttachmentCharacters {
          conversation.content.attachmentProblem = .tooLong
        } else {
          conversation.content.attachments = others + [attachment]
        }
      case .failure(let failure):
        let problem = AskAttachmentProblem(failure)
        let silent = quietly && (problem == .noSelection || problem == .selectionUnreadable)
        if !silent { conversation.content.attachmentProblem = problem }
      }
    case .success(let captured):
      let others = conversation.content.attachments.filter { $0.kind != .selection }
      let attachment = AskAttachment(kind: .selection, text: captured.text)
      if Self.attachmentLength(others + [attachment]) > AskLimits.maxAttachmentCharacters {
        conversation.content.attachmentProblem = .tooLong
        conversation.attachedSelection = nil
      } else {
        conversation.content.attachments = others + [attachment]
        conversation.attachedSelection = captured
      }
    case .failure(let failure):
      // 読み直すと入力欄の記録が入れ替わり、前に添えた入力欄と同じかを確かめられないため、翻訳へは渡さない
      // （質問に添える文は残す。添え直すと渡せる, ASK-09）
      conversation.attachedSelection = nil
      let problem = AskAttachmentProblem(failure)
      let silent = quietly && (problem == .noSelection || problem == .selectionUnreadable)
      if !silent { conversation.content.attachmentProblem = problem }
    }
    update(conversation)
  }

  /// クリップボードの文字列を添える（ASK-03）。読む直前に前面を判定し、該当すれば読まない（ASK-04）。
  /// すでに添えたクリップボードは置き換える
  func attachClipboard() {
    guard var conversation = active, !conversation.content.isAnswering else { return }
    conversation.content.attachmentProblem = nil
    if !selection.currentFocus().decision.allowsCloudTransmission {
      conversation.content.attachmentProblem = .sensitiveInput
    } else if let text = clipboard.readText(), !text.allSatisfy(\.isWhitespace) {
      let others = conversation.content.attachments.filter { $0.kind != .clipboard }
      let attachment = AskAttachment(kind: .clipboard, text: text)
      if Self.attachmentLength(others + [attachment]) > AskLimits.maxAttachmentCharacters {
        conversation.content.attachmentProblem = .tooLong
      } else {
        conversation.content.attachments = others + [attachment]
      }
    } else {
      conversation.content.attachmentProblem = .clipboardEmpty
    }
    update(conversation)
  }

  /// 添えた文を外す
  func removeAttachment(_ kind: AskAttachment.Kind) {
    guard var conversation = active else { return }
    conversation.content.attachments.removeAll { $0.kind == kind }
    if kind == .selection { conversation.attachedSelection = nil }
    conversation.content.attachmentProblem = nil
    update(conversation)
  }

  private static func attachmentLength(_ attachments: [AskAttachment]) -> Int {
    attachments.reduce(0) { $0 + $1.text.count }
  }

  // MARK: - 送る

  /// 質問を送る（Enter）。添えている文を添え、この会話のこれまでのやり取りを添える（ASK-06）。
  /// 送っている途中・往復数の上限・空の質問なら送らずに `false` を返す
  @discardableResult
  func ask(_ question: String) -> Bool {
    guard var conversation = active, conversation.content.canAsk,
      !question.allSatisfy(\.isWhitespace)
    else { return false }
    conversation.content.history = nil
    conversation.content.attachmentProblem = nil
    conversation.content.turns.append(
      AskTurn(question: question, attachments: conversation.content.attachments))
    conversation.content.attachments = []
    // 送った選択テキストは画面から外れるため、翻訳へ渡すボタンも出さない（ASK-09）
    conversation.attachedSelection = nil
    update(conversation)
    startRequest()
    return true
  }

  /// よく使う質問のボタン（ASK-12）。添えた文があるときだけ、決まった質問を添えた文と一緒に `ask` と同じ経路ですぐ送る
  /// （同意・API キー・予算・機密の判定もそのまま通る）。入力欄に打った文は送らず、そのまま残す（呼び出し側が消さない）。
  /// 添えた文がない・送れない状態（送信中・往復数の上限）なら送らずに `false` を返す
  @discardableResult
  func ask(_ quick: AskQuickQuestion) -> Bool {
    guard let content = active?.content, content.showsQuickQuestions else { return false }
    return ask(quick.question)
  }

  /// 回答を得られなかった質問を、同じ質問・同じ添えた文でもう一度送る（利用者の操作だけで送り直す, AI-04）
  func retry() {
    guard var conversation = active, let last = conversation.content.turns.last,
      case .failed(let problem) = last.phase, problem.canRetry
    else { return }
    conversation.content.turns[conversation.content.turns.count - 1] = AskTurn(
      question: last.question, attachments: last.attachments)
    update(conversation)
    startRequest()
  }

  private func startRequest() {
    stopRequest()
    requestNumber += 1
    let number = requestNumber
    askTask = Task { [weak self] in
      await self?.send(number: number)
    }
  }

  /// 進行中の送信が終わるまで待つ（テストで、回答が届き終わった後を確かめるのに使う）
  func waitForAnswer() async {
    await askTask?.value
  }

  private func stopRequest() {
    askTask?.cancel()
    askTask = nil
  }

  /// 最後の質問を1回送り、届いた回答をパネルへ出す。失敗しても送り直さない（AI-04）
  private func send(number: Int) async {
    guard let conversation = active, let turn = conversation.content.turns.last else { return }
    let exchanges = conversation.content.turns.dropLast().filter(\.isExchange).map {
      AskExchange(question: $0.question, attachments: $0.attachments, answer: $0.answer)
    }
    // スタイル区分を求める前に前面を判定し、該当すれば送らない（ASK-04）
    let focus = selection.currentFocus()
    guard focus.decision.allowsCloudTransmission else {
      fail(number, .sensitiveInput)
      return
    }
    let style = sender.preferences().usesAppStyle ? sender.style(forApp: focus.target?.app) : nil
    let request = AskRequest(
      question: turn.question, attachments: turn.attachments, history: exchanges, style: style)
    if let issue = request.issue {
      fail(number, AskProblem(.request(issue)))
      return
    }
    // 送る前と送る直前に、その時点の前面で判定し直す（ASK-04）
    let start = await sender.send(
      request,
      sensitivity: { [weak self] in
        // 判定できなければ送らない（7章）
        self?.selection.currentFocus().decision ?? SelectionReplacer.undeterminedDecision
      })
    guard isCurrent(number) else { return }
    let events: StoppableAsyncStream<AskEvent>
    switch start {
    case .unavailable(let problem):
      fail(number, problem)
      return
    case .started(let stream):
      events = stream
    }
    for await event in events {
      guard isCurrent(number) else { return }
      switch event {
      case .partial(let text):
        updateLastTurn(number) { $0.answer = text }
      case .finished(let answer):
        updateLastTurn(number) { turn in
          turn.answer = answer.text
          turn.phase = .finished
        }
        recordHistory()
        return
      case .failed(let failure):
        fail(number, AskProblem(failure))
        return
      }
    }
    // 終わりの知らせがないまま閉じた（止めたときは今の送信でないとして何もしない）
    fail(number, .failed)
  }

  /// 送らなかった・得られなかった理由を出す。届いた途中の回答は残さない（会話にも履歴にも入れない）
  private func fail(_ number: Int, _ problem: AskProblem) {
    updateLastTurn(number) { turn in
      turn.answer = ""
      turn.phase = .failed(problem)
    }
  }

  private func isCurrent(_ number: Int) -> Bool {
    number == requestNumber && active != nil && !Task.isCancelled
  }

  private func updateLastTurn(_ number: Int, _ change: (inout AskTurn) -> Void) {
    guard isCurrent(number), var conversation = active, !conversation.content.turns.isEmpty
    else { return }
    change(&conversation.content.turns[conversation.content.turns.count - 1])
    update(conversation)
  }

  private func update(_ conversation: ActiveConversation) {
    var conversation = conversation
    conversation.content.translation =
      conversation.attachedSelection == nil ? nil : translationAvailability()
    active = conversation
    presenter.showPanel(conversation.content)
  }

  // MARK: - 止める・閉じる

  /// 回答を止める。届いた分は残す（ASK-05）。止めたやり取りは、届いた分があれば会話と履歴に入れる
  func stop() {
    guard var conversation = active, conversation.content.isAnswering else { return }
    stopRequest()
    requestNumber += 1
    conversation.content.turns[conversation.content.turns.count - 1].phase = .stopped
    update(conversation)
    recordHistory()
  }

  /// Esc：履歴を探している間は履歴を閉じ、回答が届いている途中なら止め、それ以外はパネルを閉じる
  func escape() {
    guard let conversation = active else { return }
    if conversation.content.history != nil {
      closeHistory()
    } else if conversation.content.isAnswering {
      stop()
    } else {
      close()
    }
  }

  /// パネルを閉じる。送信中なら止める。会話は終わり、次に開くと新しい会話になる（ASK-06）。
  ///
  /// 回答を入れている間（パネルはもう閉じている）は `onFinish` を呼ばない。入れ終えたときに一度だけ呼び、
  /// 入れている途中に開き直した次の会話の調停を、古い挿入の完了が終えないようにする
  func close() {
    finishConversation()
    guard !isInserting else { return }
    onFinish?()
  }

  /// 送信を止め、パネルを閉じる。止めた途中の回答は、届いた分があれば履歴に残す
  private func finishConversation() {
    if active?.content.isAnswering == true { stop() }
    stopRequest()
    historySearch?.cancel()
    guard active != nil else { return }
    active = nil
    presenter.dismissPanel()
  }

  // MARK: - 翻訳へ渡す

  /// 添えている選択テキストで翻訳を始める（ASK-09, #447）。
  /// 送ると選択テキストを手放し、回答の途中は添えられないため、回答の途中には渡さない。
  ///
  /// 押したときに設定と同意を読み直し、翻訳がオフ・翻訳の同意がなければ、渡さずに理由を出す（聞く側の同意では翻訳を送らない）。
  /// 渡せるときは、聞くパネルを閉じて調停を終えてから、添えたときの入力欄・範囲・文を翻訳へ渡す。
  /// 翻訳側が、機密の判定を済ませてから選択を読み直し、同じでなければ始めない。翻訳側の確認（機密・同意・予算）は省かない
  func translateSelection() {
    guard let conversation = active, let attached = conversation.attachedSelection else { return }
    guard translationAvailability() == .available else {
      update(conversation)
      return
    }
    let selection = selection
    let handoff = TranslationHandoff(
      range: attached.range, text: attached.text,
      isSameField: { selection.currentFocus().target?.id == attached.target })
    finishConversation()
    onFinish?()
    onTranslate?(handoff)
  }

  // MARK: - コピー・挿入

  /// `index` 番目のやり取りの回答をコピーする。コピーできたら `true`
  @discardableResult
  func copyAnswer(at index: Int) -> Bool {
    guard let turn = active?.content.turns[safe: index], turn.hasUsableAnswer else { return false }
    return presenter.copy(turn.answer)
  }

  /// `index` 番目のやり取りの回答を、開いたときの入力欄へ入れる（ASK-05）。
  ///
  /// パネルを閉じて（前面のアプリへキー入力を戻して）から入れる。会話はここで終わる。
  /// 入れられなければ挿入部品がコピーできるプレビューへ退避し、成功不明でも再試行しない（INS-05）
  @discardableResult
  func insertAnswer(at index: Int) async -> InsertionReport? {
    guard !isInserting, let conversation = active, conversation.content.canInsert,
      let turn = conversation.content.turns[safe: index], turn.hasUsableAnswer
    else { return nil }
    isInserting = true
    defer { isInserting = false }
    finishConversation()
    let report = await inserter.insert(turn.answer, recordedTarget: conversation.recordedTarget)
    if case .finished(let result) = report.outcome, result.mayHaveInserted {
      let verified = if case .verified = result { true } else { false }
      presenter.showNotice(.inserted(verified: verified))
    }
    onFinish?()
    return report
  }

  // MARK: - 履歴

  /// 会話を履歴に保存する（設定がオンのとき。保存の可否は保存先が書き込みの中で決める, ASK-08）
  private func recordHistory() {
    guard let conversation = active else { return }
    let turns = conversation.content.turns.filter(\.isExchange).map { turn in
      AskConversation.Turn(
        question: turn.question,
        attachments: turn.attachments.map {
          AskConversation.Turn.Attachment(kind: $0.kind.historyKind, text: $0.text)
        },
        answer: turn.answer)
    }
    guard !turns.isEmpty else { return }
    let record = AskConversation(
      id: conversation.id, startedAt: conversation.startedAt, turns: turns)
    let previous = historyWrite
    let history = history
    historyWrite = Task {
      await previous?.value
      await history.record(
        record, startDecision: conversation.startDecision,
        generation: conversation.historyGeneration)
    }
  }

  /// 履歴の保存が終わるまで待つ（テストで使う）
  func waitForHistory() async {
    await historyWrite?.value
    await historySearch?.value
  }

  /// 履歴の操作の前に、最新の設定で履歴がオンかを確かめ、表示（`historyEnabled`）をそろえる。
  /// オフに切り替わっていたら履歴の表示を閉じ、操作しない（ASK-08）。オンに戻っていれば、また履歴を開ける
  private func historyStillEnabled() -> Bool {
    let enabled = history.isEnabled
    guard var conversation = active else { return false }
    if !enabled {
      historySearch?.cancel()
      conversation.content.history = nil
    }
    if conversation.content.historyEnabled != enabled || !enabled {
      conversation.content.historyEnabled = enabled
      update(conversation)
    }
    return enabled
  }

  /// 履歴を探す画面を開く（⌘↑）。履歴がオフなら何もしない（ASK-08）
  func openHistory() {
    guard let conversation = active, !conversation.content.isAnswering, historyStillEnabled(),
      var current = active
    else { return }
    current.content.history = AskHistoryBrowser()
    update(current)
    searchHistory("")
  }

  /// 履歴を `query` で探す。質問か回答に含むものを新しい順に出す。消している途中の会話は出さない
  func searchHistory(_ query: String) {
    guard active?.content.history != nil, historyStillEnabled(), var conversation = active
    else { return }
    conversation.content.history?.query = query
    update(conversation)
    historySearch?.cancel()
    historySearchNumber += 1
    let number = historySearchNumber
    // 探し始める前の全削除の世代。結果を出す・開き直すときに比べ、その間に全部消していたら結果を使わない
    let generation = history.currentGeneration()
    let history = history
    historySearch = Task { [weak self] in
      let results = await history.conversations(matching: query)
      guard !Task.isCancelled else { return }
      self?.showHistoryResults(results, number: number, generation: generation)
    }
  }

  private func showHistoryResults(
    _ results: [AskConversation], number: Int, generation: InputHistoryRemovalGate.Generation
  ) {
    // 探している間に履歴をオフにしたら、結果を出さずに履歴の表示を閉じる
    guard number == historySearchNumber, active?.content.history != nil, historyStillEnabled(),
      var conversation = active
    else { return }
    // 探している間に設定画面から全部消していたら、消す前の結果を出さず、出している一覧も消して探し直す
    guard generation == history.currentGeneration() else {
      conversation.content.history?.results = []
      conversation.content.history?.generation = nil
      update(conversation)
      searchHistory(conversation.content.history?.query ?? "")
      return
    }
    conversation.content.history?.results = results.filter { !pendingRemovals.contains($0.id) }
    conversation.content.history?.generation = generation
    update(conversation)
  }

  /// 設定画面から履歴を全部消したとき。出している一覧を消し、履歴がオンなら探し直す（オフなら履歴の表示を閉じる, ASK-08）
  func historyRemovedAll() {
    guard var conversation = active, let browser = conversation.content.history else { return }
    conversation.content.history?.results = []
    conversation.content.history?.generation = nil
    update(conversation)
    searchHistory(browser.query)
  }

  /// 出している結果を探した後に、設定画面から履歴を全部消していたら、結果を捨てて探し直す。捨てたら `false`
  private func historyResultsStillValid() -> Bool {
    guard var conversation = active, let browser = conversation.content.history else {
      return false
    }
    guard browser.generation != history.currentGeneration() else { return true }
    conversation.content.history?.results = []
    conversation.content.history?.generation = nil
    update(conversation)
    searchHistory(browser.query)
    return false
  }

  /// 履歴を探す画面を閉じる
  func closeHistory() {
    guard var conversation = active, conversation.content.history != nil else { return }
    historySearch?.cancel()
    conversation.content.history = nil
    update(conversation)
  }

  /// 履歴の会話を開き直す。続けて質問すると、その会話のやり取りを添え、同じ上限で数える（ASK-06）。
  /// 消している途中の会話は開き直さない
  func reopen(_ id: UUID) {
    guard let conversation = active, !conversation.content.isAnswering,
      !pendingRemovals.contains(id),
      conversation.content.history?.results.contains(where: { $0.id == id }) == true,
      historyStillEnabled(), historyResultsStillValid(), var current = active,
      let found = current.content.history?.results.first(where: { $0.id == id })
    else { return }
    historySearch?.cancel()
    current.id = found.id
    current.startedAt = found.startedAt
    current.content.turns = found.turns.map { turn in
      AskTurn(
        question: turn.question,
        attachments: turn.attachments.map {
          AskAttachment(kind: AskAttachment.Kind(historyKind: $0.kind), text: $0.text)
        },
        answer: turn.answer, phase: .finished)
    }
    current.content.history = nil
    current.content.attachmentProblem = nil
    // 開き直した会話と関係のない選択を翻訳へ渡さない（ASK-09）
    current.content.attachments.removeAll { $0.kind == .selection }
    current.attachedSelection = nil
    update(current)
  }

  /// 履歴を1件消す（ASK-08）。
  ///
  /// 待つ前に一覧から外し、消し終わるまで開き直せないようにする。開いている会話を消すときは、待つ前に新しい会話として扱い、
  /// この後の保存で消した会話を作り直さない。削除は保存と同じ列に並べ、予約済みの保存が削除の後に書き込んで消した会話が戻らないようにする。
  /// 消し終えたら一覧を探し直す（消せなかったときは、もう一度操作できるようになる）
  func removeHistory(_ id: UUID) async {
    guard active?.content.history != nil, !pendingRemovals.contains(id), historyStillEnabled(),
      var conversation = active
    else { return }
    pendingRemovals.insert(id)
    conversation.content.history?.results.removeAll { $0.id == id }
    if conversation.id == id {
      conversation.id = UUID()
      conversation.startedAt = now()
    }
    update(conversation)
    let previous = historyWrite
    let history = history
    let removal = Task {
      await previous?.value
      return await history.remove(id)
    }
    historyWrite = Task { _ = await removal.value }
    _ = await removal.value
    pendingRemovals.remove(id)
    // 削除の前に始めた検索が後から返ると消した会話が一覧に戻るため、消し終えたら（消せなかったときも）探し直す
    if let query = active?.content.history?.query {
      searchHistory(query)
    }
  }
}

extension AskAttachment.Kind {
  fileprivate var historyKind: AskConversation.Turn.AttachmentKind {
    switch self {
    case .selection: .selection
    case .clipboard: .clipboard
    }
  }

  fileprivate init(historyKind: AskConversation.Turn.AttachmentKind) {
    switch historyKind {
    case .selection: self = .selection
    case .clipboard: self = .clipboard
    }
  }
}

extension Array {
  fileprivate subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
