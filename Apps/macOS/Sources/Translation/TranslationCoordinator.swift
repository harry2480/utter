import Foundation
import UtterAI
import UtterCore
import UtterPersistence
import UtterText

/// 翻訳のアプリ側の流れ（2.8節 TRN-01〜05・07・08, #441）。
///
/// 選択範囲の取得 → 原文の言語の判定 → 送信（`TranslationRequestSending`。本番は `TranslationRouter` で Claude へ）
/// → 訳案を届いた順にパネルへ → 選んだ訳案で置き換え → 元に戻す、を進める。
/// 録音のセッション・Edit Mode・気軽に聞くとの調停（`PanelFeatureArbiter`）とショートカットは、呼び出し側が行う。
/// - 開始時に機密・除外アプリ・パスワード欄を判定し、該当すれば選択を読まずに通知だけ出して終える（TRN-02、例外9）
/// - 原文と判定した言語を先に出し、訳案は届いた順に埋める（TRN-03）。訳す先と同じ言語なら送らず、別の言語を選べる（例外7）
/// - 送るたびに、選択を読んだ入力欄と開始時の前面アプリで判定し直す（7章）。同意・予算・API キーは送信側が確かめる
/// - 失敗しても自動で送り直さない。送り直すのは利用者の「もう一度」だけ（TRN-07、例外10）
/// - 置き換えの前に、同じ入力欄・同じ範囲に原文が残っているかを確かめ、変わっていればコピーへ退避する（TRN-04、例外6）。
///   置き換えは読み戻して確かめ、成功不明でも再試行しない（INS-05、例外4・5）
/// - 置き換えた後に別の訳案へ替えるときは、置き換えた範囲に前の訳案が残っているかを確かめて置き換える。元に戻す先は最初の原文のまま
/// - 元に戻すときは、置き換えた範囲が訳案のままなら原文へ書き戻し、書き換えられていれば上書きせず原文を退避する（TRN-05）
/// - 原文・訳案はログに出さない（TRN-11）。履歴は設定でオンのときだけ、この Mac の中に残す（TRN-12）。
///   機密・除外アプリ・パスワード欄で始めた翻訳（打った文では、打ったときの前面）は残さない
/// - 翻訳ウィンドウは翻訳がない空の状態でも開いておける（TRN-14）。下の入力欄に打った文も訳せるが、置き換え先がないため
///   コピーだけ使える（TRN-13）。履歴から開き直した翻訳も同じくコピーだけ（TRN-12）。打った文・履歴の翻訳を送るときは、
///   選択の代わりに、送る直前の前面（フォーカス中の要素と前面アプリ）で判定する（気軽に聞くと同じ）
/// - 訳案は端末の中の音声合成で読み上げる（#443）。その言語の声がなければ出さない。閉じる・別の訳案を選ぶ・訳し直すと止める。
///   パネルを開いている間は録音を始めない（`PanelFeatureArbiter`）ため、閉じるときに止めれば録音中に読み上げない
/// - チップで言い直す・戻し訳を出す（TRN-06, #442）。どちらも操作1回につき1回だけ送り、送るたびに同意・予算・機密を確かめる（TRN-07）。
///   言い直している間も前の訳案を残し、そこから置き換え・コピーできる。失敗しても前の訳案は残し、自動で送り直さない。
///   送っている間はほかの送信を始めない
/// - 「@」で状況を決める・外すと、同じ原文で訳し直す（TRN-06, #442）。状況は訳す・言い直すときに利用者自身の指示として添え（CTX-03）、
///   戻し訳には添えない。決めた状況は、開始時の入力欄・前面アプリで送ってよいときだけ直近の状況に保存する
/// - キーフレーズ（TRN-15）は、設定「キーフレーズを出す」がオンのとき、最初の翻訳（訳す先の切り替え・状況・もう一度を含む）の
///   同じ1回の応答で求める。全体が届いて検証を通ってから出し、訳し直すと消す。言い直し・戻し訳では求めず、前のキーフレーズを残す。
///   履歴にも訳案と一緒に保存し、開き直すと出す。カードの開閉は次の翻訳の初期値として覚える
/// - 調整パネル（TRN-16）で選んだ AI モデル・翻訳スタイル・ヨミガナ・Enter で送信は、設定に保存して次の送信から使う。
///   いま出ている訳案は言い直さない（送信も始めない）。ヨミガナは訳す先が日本語のときだけ、訳す・言い直すときの同じ1回の応答で求め、
///   表示するだけで置き換え・コピーには使わない。履歴には残さない
/// - 続きの質問（TRN-17）は、訳案が届き終わった後に、前の訳案（原文・訳案・解説）とこの翻訳でのこれまでのやり取りを材料に
///   質問1回につき1回だけ送る。確認（翻訳の同意・API キー・予算・送る直前の機密の判定）とモデルは翻訳と同じ。
///   回答は届いた順に出し、止めると届いた分を残す。回答はコピーだけ使え、置き換えには使わない。
///   訳し直すと消し、言い直し・戻し訳では残す。履歴には訳案と一緒に保存し、開き直すと出す
@MainActor
final class TranslationCoordinator {
  /// 原文をどこから得たか
  private enum Origin {
    /// 他のアプリで選んだ文。置き換え・元に戻す先の入力欄と範囲を持つ
    case selection(CapturedSelection)
    /// 下の入力欄に打った文
    case typed
    /// 履歴から開き直した翻訳
    case history
  }

  /// 開いている翻訳
  private struct ActiveTranslation {
    let origin: Origin
    var content: TranslationPanelContent
    let generation: Int
    /// 履歴に保存するときの ID（同じ翻訳は置き換える）
    let historyID: UUID
    /// 翻訳を始めた時刻（履歴の作成時刻）
    let startedAt: Date
    /// 翻訳を始めたときの入力先の判定。機密入力なら履歴に残さない（TRN-12）
    let startDecision: SensitiveInputDecision
    /// 翻訳を始めた時点の履歴の全削除の世代
    let historyGeneration: InputHistoryRemovalGate.Generation
    /// 選んだ文を原文のカードで直して訳し直した翻訳なら、元の選択。置き換えには使わず、送る直前の判定にだけ使う
    var editedFrom: CapturedSelection?

    /// 選んだ文の翻訳なら、その入力欄と範囲
    var selection: CapturedSelection? {
      if case .selection(let captured) = origin { captured } else { nil }
    }

    /// 送る前と送る直前に判定する選択。選んだ文の翻訳と、それを直して訳し直した翻訳では元の選択（7章）
    var judgedSelection: CapturedSelection? { selection ?? editedFrom }
  }

  private let selection: SelectionReplacer
  private let detector: any LanguageDetecting
  private let presenter: any TranslationPresenting
  private let sender: any TranslationRequestSending
  private let speaker: any TranslationSpeaking
  private let history: any TranslationHistoryAccess
  private let usage: any TranslationUsageReading
  private let now: () -> Date

  /// ウィンドウを開いているか。翻訳がない空の状態でも開いている（TRN-14）
  private var isWindowOpen = false
  private var active: ActiveTranslation?
  /// 左の一覧に出している履歴（新しい順）
  private var historyEntries: [TranslationHistoryEntry] = []
  /// 一覧（`historyEntries`）を読み始めた時点の履歴の全削除の世代。開き直す前に今の世代と比べる
  private var historyEntriesGeneration: InputHistoryRemovalGate.Generation?
  /// 空のウィンドウで利用者が選んだ訳す先。次に打った文はこの言語へ訳す（表示と送る先を食い違わせない）
  private var chosenEmptyTarget: TextLanguage?
  /// 履歴の保存・読み込み。テストで終わりを待つ
  private var historyWrite: Task<Void, Never>?
  /// 履歴へ書き込みを頼んだ数と、書き込みを終えた数。一覧が書き込みを終えた後に読んだものかを見分ける
  private var historyWritesRequested = 0
  /// 左の一覧で消した履歴（TRN-12）。積んであった・後から来る同じ件の書き込みを断り、消した件を生き返らせない
  private var deletedHistoryIDs: Set<UUID> = []
  /// 最後に読めた一覧での並び（TRN-12）。同じ更新時刻の行は保存層が書き込み順で並べるため、消せずに戻す位置に使う
  private var historyOrder: [UUID: Int] = [:]
  /// 消してから「元に戻す」を出しておく間
  var historyUndoDelay: Duration = .seconds(5)
  /// 直前に消した履歴の写しと、消したときの全削除の世代。「元に戻す」で書き直す
  private var undoableDeletion:
    (
      entry: TranslationHistoryEntry, generation: InputHistoryRemovalGate.Generation,
      expiry: Task<Void, Never>
    )?
  private var historyWritesFinished = 0
  /// 一覧（`historyEntries`）を読み始めた時点で書き込みを終えていた数
  private var historyEntriesReflectsWrites = 0
  private var historyLoad: Task<Void, Never>?
  private var historyLoadNumber = 0
  /// 履歴がオフで保存しなかった翻訳の履歴 ID。オンに戻しても、その翻訳（オフの間の訳案・会話を含む）は後から保存しない。
  /// 今の翻訳が替わった後に積まれていた書き込みも同じ印で止める。保存済みの行を開き直したら（オフの間の内容を含まないため）外す
  private var refusedHistoryIDs: Set<UUID> = []
  /// 書き込みを一覧に読み込むのを待ってから開く履歴と、頼んだときの世代（その後に別の翻訳を始めていれば開かない）
  private var pendingHistoryOpen: (id: UUID, generation: Int)?
  /// 一覧に出している「履歴が有効か」。設定が変わったときに読み直すかの判定に使う
  private var shownHistoryEnabled: Bool?
  private var usageLoad: Task<Void, Never>?
  /// 置き換えて、元に戻せる範囲
  private var committed: ReplacedSelection?
  private var generation = 0
  /// 進行中の送信。訳し直し・閉じるときに止める
  private var translationTask: Task<Void, Never>?
  /// 直前に中断した送信（テストで後始末を待つため）
  private var cancelledTranslationTask: Task<Void, Never>?
  /// 進行中の送信の番号。古い送信の訳案をパネルに出さない
  private var requestNumber = 0
  /// 置き換え・元に戻すの途中か。読み戻しを待つ間に重ねて操作されても、二重に書き換えない
  private var isWriting = false
  /// 訳案の世代。訳し直す・言い直しが届き終わると増やす（戻し訳では増やさない）。
  /// 読み戻しを待つ間に訳案が差し替わったら、新しい訳案を置き換え済みにしない
  private var candidateGeneration = 0
  /// 読み上げの番号。止めた後に届いた「読み終えた」を今の読み上げのものと取り違えない
  private var speechNumber = 0

  /// ウィンドウを開いたときに1回呼ぶ。画像の文字認識の準備に使う（TRN-14）
  var onOpen: (() -> Void)?
  /// パネルを閉じた（始められなかったときを含む）ときに1回呼ぶ。調停の終了に使う
  var onFinish: (() -> Void)?

  /// - Parameter sensitivePolicy: 機密入力の判定。利用者の除外アプリを反映するため、判定のたびに呼ぶ（7章）
  init(
    inspector: any InsertionTargetInspector,
    field: any SelectionFieldAccess,
    permissions: any InsertionPermissions,
    clock: any InsertionClock,
    detector: any LanguageDetecting,
    presenter: any TranslationPresenting,
    sender: any TranslationRequestSending,
    speaker: any TranslationSpeaking,
    history: any TranslationHistoryAccess = DisabledTranslationHistory(),
    usage: any TranslationUsageReading = NoTranslationUsage(),
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy = { SensitiveInputPolicy() },
    timing: InsertionTiming = InsertionTiming(),
    now: @escaping () -> Date = { Date() }
  ) {
    selection = SelectionReplacer(
      inspector: inspector, field: field, permissions: permissions, clock: clock,
      sensitivePolicy: sensitivePolicy, timing: timing)
    self.detector = detector
    self.presenter = presenter
    self.sender = sender
    self.speaker = speaker
    self.history = history
    self.usage = usage
    self.now = now
  }

  /// ウィンドウを開いているか（翻訳がない空の状態を含む）
  var isOpen: Bool { isWindowOpen }

  /// 出している翻訳の内容。開いていない・空の状態なら `nil`
  var content: TranslationPanelContent? { active?.content }
  /// いまの翻訳を保存する履歴の件（テスト用）
  var activeHistoryIDForTesting: UUID? { active?.historyID }

  /// 元に戻せる置き換えがあるか
  var canUndo: Bool { committed != nil }

  // MARK: - 開始

  /// フォーカス中の入力欄の選択テキストで翻訳を始める。始められなければ理由を返す。
  /// 何も選んでいない・読めないときは、理由を返したうえで空のウィンドウを開く（開いたままなので `onFinish` は呼ばない, TRN-14）。
  /// 空のウィンドウも開かないとき（機密の入力先・許可がない・引き継いだ選択が違う）は、通知して `onFinish` を呼ぶ。
  ///
  /// 元に戻せる置き換えは手放す（元に戻せるのは直前の翻訳の1件だけ）。開いているパネルがあれば、その中身で始め直す
  /// （調停は開いたまま引き継ぐため `onFinish` は呼ばない。空のウィンドウも開かないときは閉じて呼ぶ）。
  ///
  /// - Parameter handoff: 気軽に聞くで添えた選択（ASK-09, #447）。渡されたら、ほかと同じく機密の判定を済ませてから選択を読み直し、
  ///   添えたときと同じ入力欄・同じ範囲・同じ文でなければ（読めないときを含む）始めずに通知する。
  ///   機密・アクセシビリティの許可で読まなかったときは、渡されないときと同じ理由を出す
  /// - Returns: 始められなかったときの理由。添えたときと選択が変わっていたときは `nil` のまま `onFinish` を呼ぶ
  @discardableResult
  func begin(handoff: TranslationHandoff? = nil) -> SelectionCaptureFailure? {
    settleFollowUp(showsPanel: false)
    stopTranslation()
    stopSpeaking()
    if isWindowOpen {
      active = nil
      isWindowOpen = false
      presenter.dismissPanel()
    }
    generation += 1

    let captured: CapturedSelection
    var canReplace = true
    // 引き継ぎのときは、値と選択範囲を確かめられる入力欄だけを使う（選択中の文だけを読む経路は使わない）
    let reading =
      handoff == nil
      ? selection.captureAllowingTextOnly(includingDocument: true)
      : selection.capture().map { SelectionReading(selection: $0, canReplace: true) }
    switch reading {
    case .success(let value):
      // 値と選択範囲を確かめられない場所（Electron 製アプリの本文・Web ページなど）では、選択中の文だけを読み、
      // 置き換えずにコピーだけ使える翻訳にする
      captured = value.selection
      canReplace = value.canReplace
    case .failure(let failure):
      // 何も選んでいない・読めないときは、代わりに打てるよう空のウィンドウを開く（TRN-14）
      if handoff == nil, Self.opensEmptyWindow(for: failure) {
        openWindow()
        if failure == .selectionUnreadable { presenter.showNotice(.openedWithoutSelection) }
        return failure
      }
      presenter.showNotice(Self.notice(for: failure, handoff: handoff))
      onFinish?()
      return failure
    }
    if let handoff, !handoff.matches(captured) {
      presenter.showNotice(.selectionChangedSinceAsk)
      onFinish?()
      return nil
    }
    // 元に戻せる置き換えは、新しい翻訳を始めるときだけ手放す（空のウィンドウを開くだけなら残す）
    committed = nil
    startSelection(captured, canReplace: canReplace)
    return nil
  }

  /// 選択を読めなかったとき、空のウィンドウを開くか。読まない入力先（7章）・アクセシビリティの許可がないときは開かずに理由を出す
  private static func opensEmptyWindow(for failure: SelectionCaptureFailure) -> Bool {
    switch failure {
    case .noSelection, .targetMissing, .selectionUnreadable: true
    case .accessibilityNotTrusted, .sensitiveInput: false
    }
  }

  /// 後ろに下がった翻訳ウィンドウを開いたまま、前面のアプリで選んだ文を読んで、そのウィンドウで訳す（TRN-14）。
  /// 読めなければウィンドウの中身は変えずに理由を返す（通知・前に出すのは呼び出し側）。開いていなければ `begin()` と同じ
  @discardableResult
  func beginInOpenWindow() -> SelectionCaptureFailure? {
    guard isWindowOpen else { return begin() }
    switch selection.captureAllowingTextOnly(includingDocument: true) {
    case .failure(let failure):
      return failure
    case .success(let value):
      settleFollowUp(showsPanel: false)
      stopTranslation()
      stopSpeaking()
      // `begin()` と同じく、元に戻せる置き換えは手放す（前の選択範囲を新しい訳案で書き換えない）
      committed = nil
      presenter.endEditing()
      generation += 1
      chosenEmptyTarget = nil
      startSelection(value.selection, canReplace: value.canReplace)
      return nil
    }
  }

  /// 読んだ選択で翻訳を始める。ウィンドウが閉じていれば開く
  private func startSelection(_ captured: CapturedSelection, canReplace: Bool) {
    let isPage = TranslationPageLink(captured.text) != nil
    let detected = detector.detect(captured.text)
    let sourceLanguage: TextLanguage? =
      if !isPage, case .language(let language) = detected { language } else { nil }
    let preferences = sender.preferences()
    let target =
      isPage
      ? Self.pageTarget(preferences) : Self.initialTarget(for: detected, preferences: preferences)
    var content = TranslationPanelContent(
      source: captured.text, sourceLanguage: sourceLanguage, target: target,
      canSpeak: !isPage && speaker.canSpeak(target),
      recentSituations: preferences.recentSituations)
    // ページの訳でリンクを置き換えない（TRN-19）
    content.canReplace = canReplace && !isPage
    content.keyPhrasesExpanded = preferences.keyPhrasesExpanded
    active = makeActive(
      .selection(captured), content: content,
      startDecision: selection.sensitivity(of: captured.target, app: captured.app))
    openWindowIfNeeded()
    startTranslation()
  }

  private func makeActive(
    _ origin: Origin, content: TranslationPanelContent, startDecision: SensitiveInputDecision,
    historyID: UUID = UUID(), startedAt: Date? = nil,
    historyGeneration: InputHistoryRemovalGate.Generation? = nil
  ) -> ActiveTranslation {
    // 保存済みの行を開き直した（オフの間の内容を含まない）なら印を外し、履歴がオフの間に始めた翻訳には印を付ける
    if history.isEnabled {
      refusedHistoryIDs.remove(historyID)
    } else {
      refusedHistoryIDs.insert(historyID)
    }
    return ActiveTranslation(
      origin: origin, content: content, generation: generation, historyID: historyID,
      startedAt: startedAt ?? now(), startDecision: startDecision,
      historyGeneration: historyGeneration ?? history.currentGeneration())
  }

  /// ウィンドウを開いたときに一度だけ、履歴の一覧と今月の推定費用を読む
  private func openWindowIfNeeded() {
    guard !isWindowOpen else { return }
    isWindowOpen = true
    presenter.showAdjustOptions(adjustOptions)
    presenter.showWritingStyles(sender.preferences().writingStyles)
    reloadHistory()
    reloadUsage()
    onOpen?()
  }

  // MARK: - 空のウィンドウ・打った文・履歴

  /// 翻訳のない空のウィンドウを開く（本体ウィンドウの入口・何も選ばないショートカット, TRN-14）。選択は読まない。開いていれば何もしない
  func openWindow() {
    guard !isWindowOpen else { return }
    stopTranslation()
    stopSpeaking()
    generation += 1
    active = nil
    chosenEmptyTarget = nil
    presenter.showEmpty(target: emptyTarget, keepsSituation: false)
    openWindowIfNeeded()
  }

  /// 「あたらしく翻訳」。訳している翻訳を止めて、空の状態（下の入力欄に打てる状態）にする。元に戻せる置き換えは残す
  func startNew() {
    guard isWindowOpen else { return }
    settleFollowUp(showsPanel: false)
    stopTranslation()
    stopSpeaking()
    generation += 1
    active = nil
    chosenEmptyTarget = nil
    presenter.showEmpty(target: emptyTarget, keepsSituation: false)
    showHistoryList()
  }

  /// 空の状態で出す訳す先。パネルで直前に選んだ言語、なければ訳す先の既定
  private var emptyTarget: TextLanguage {
    let preferences = sender.preferences()
    return TextLanguage(rawValue: preferences.lastTarget ?? preferences.defaultTarget)
  }

  /// 原文のカードで直した文を訳し直す（TRN-14）。置き換えには使わず、コピーだけ使える。
  /// 元が選んだ文なら、打った文と違い、送る前と送る直前に元の入力欄とアプリで判定し直す
  /// （元のアプリを後から除外したら、直した文も送らない, 7章）。空白だけなら何もせず `false`
  @discardableResult
  func translateEditedSource(_ text: String) -> Bool {
    let editedFrom = active?.judgedSelection
    guard
      startTyped(
        // 直した原文も、添えていた文体で訳し直す（訳す先が日本語でなければ関西弁などは外す）
        text, situation: nil, writingStyle: active?.content.writingStyle, mode: .translate,
        startDecision: editedFrom.map(decision(of:)))
    else { return false }
    active?.editedFrom = editedFrom
    return true
  }

  /// 選択を読んだ入力欄と開始時の前面アプリでの判定
  private func decision(of captured: CapturedSelection) -> SensitiveInputDecision {
    selection.sensitivity(of: captured.target, app: captured.app)
  }

  /// 下の入力欄に打った文を訳す（TRN-13）。置き換え先がないため、コピーだけ使える。
  /// 送るたびに、選択の代わりに送る直前の前面で機密を判定する。空白だけなら何もせず `false`
  ///
  /// - Parameter situation: 入力画面の「@」で選んだ文脈や訳し方（TRN-14・#442）。リンク（URL 翻訳）では使わない
  @discardableResult
  func translateTyped(
    _ text: String, situation: String? = nil, writingStyle: TranslationAppliedWritingStyle? = nil
  ) -> Bool {
    startTyped(text, situation: situation, writingStyle: writingStyle, mode: .translate)
  }

  /// 打った・貼り付けた会話（メール・DM などのやり取り）を、話し手ごとに訳す（入力画面の「会話を翻訳」, TRN-14）。
  /// 文体は、あとで返信を訳すときに添える。送れない（ウィンドウが閉じている・空・リンク・状況が長すぎる）ときは `false`
  func translateConversation(
    _ text: String, situation: String? = nil, writingStyle: TranslationAppliedWritingStyle? = nil
  ) -> Bool {
    guard TranslationPageLink(text.trimmingCharacters(in: .whitespacesAndNewlines)) == nil else {
      return false
    }
    return startTyped(text, situation: situation, writingStyle: writingStyle, mode: .conversation)
  }

  /// 会話の訳の下で書いた返信を、会話の相手の言語に訳す（TRN-14）。会話は言い回しの参考として添える。
  /// 送れない（会話の訳が届いていない・送っている途中・空・長すぎる）ときは `false`
  @discardableResult
  func replyToConversation(_ draft: String) -> Bool {
    guard var translation = active, translation.content.canReplyToConversation else { return false }
    let draft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !draft.isEmpty, draft.count <= TranslationLimits.maxSourceCharacters else { return false }
    // 相手の言語は会話の言語。判定できなければ、日本語を選んだときの訳す先にする
    let target =
      translation.content.sourceLanguage
      ?? TextLanguage(rawValue: sender.preferences().targetForJapanese)
    translation.content.conversationReply = TranslationConversationReplyState(
      draft: draft, target: target)
    active = translation
    presenter.showPanel(translation.content)
    startRequest(.conversationReply(conversation: translation.content.source))
    return true
  }

  /// 会話の返信の訳をコピーする（TRN-14）。届き終わっていなければ `false`
  func copyConversationReply() -> Bool {
    guard let reply = active?.content.conversationReply, reply.isFinished,
      let text = reply.text
    else { return false }
    return presenter.copy(text)
  }

  /// 打った文を訳さずに添削する（入力画面の「添削する」, TRN-14）。同じ言語のまま直した文と、直した所を出す。
  /// 送れない（ウィンドウが閉じている・空・リンク・状況が長すぎる）ときは `false`
  func proofreadTyped(_ text: String, situation: String? = nil) -> Bool {
    // リンクはページを読ませる入口（TRN-19）のため、添削しない
    guard TranslationPageLink(text.trimmingCharacters(in: .whitespacesAndNewlines)) == nil else {
      return false
    }
    return startTyped(text, situation: situation, writingStyle: nil, mode: .proofread)
  }

  /// 打った文の送り方
  private enum TypedMode {
    case translate, proofread, conversation
  }

  /// `startDecision` が `nil` なら、今の前面で判定した値を翻訳を始めたときの判定にする
  private func startTyped(
    _ text: String, situation: String?, writingStyle: TranslationAppliedWritingStyle?,
    mode: TypedMode, startDecision: SensitiveInputDecision? = nil
  ) -> Bool {
    let proofreads = mode == .proofread
    guard isWindowOpen else { return false }
    let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !source.isEmpty else { return false }
    let situation = situation?.trimmingCharacters(in: .whitespacesAndNewlines)
    // 状況が上限を超えていれば送らない（入力画面で直せるよう、打った文も状況も残す）
    if let situation, situation.count > TranslationLimits.maxSituationCharacters { return false }
    settleFollowUp(showsPanel: false)
    stopTranslation()
    stopSpeaking()
    generation += 1
    let isPage = TranslationPageLink(source) != nil
    let detected = detector.detect(source)
    let sourceLanguage: TextLanguage? =
      if !isPage, case .language(let language) = detected { language } else { nil }
    let preferences = sender.preferences()
    // 空のウィンドウで訳す先を選んでいれば、それを優先する。選んでいなければ原文の言語から決める
    // （リンクは原文の言語がないため、訳す先の既定にする, TRN-19）
    let chosenTarget =
      (active == nil ? chosenEmptyTarget : nil)
      ?? (isPage
        ? Self.pageTarget(preferences)
        : Self.initialTarget(for: detected, preferences: preferences))
    // 添削は同じ言語のまま直す。原文の言語を判定できなければ、言語の名前は「原文の言語」として送る
    let target = proofreads ? (sourceLanguage ?? chosenTarget) : chosenTarget
    chosenEmptyTarget = nil
    var content = TranslationPanelContent(
      source: source, sourceLanguage: sourceLanguage, target: target,
      canSpeak: !isPage && speaker.canSpeak(target),
      recentSituations: preferences.recentSituations)
    content.canReplace = false
    content.sourceKind = .typed
    content.isProofread = proofreads
    content.isConversation = mode == .conversation && !isPage
    // 文体は訳すときだけ添える。日本語のときだけ使う文体（関西弁など）は、訳す先が日本語のときだけ（TRN-14）。
    // 訳す先で使えない文体も選んだまま持っておき、送るときに外す（あとで日本語へ訳し直せば使う）。
    // 会話を翻訳では、会話の訳には添えず、返信を訳すときに添える（訳す先を確かめるのは返信を送るとき）
    if !isPage, !proofreads, let writingStyle {
      content.writingStyle = writingStyle
    }
    content.keyPhrasesExpanded = preferences.keyPhrasesExpanded
    let startDecision = startDecision ?? selection.currentFocus().decision
    if !isPage, let situation, !situation.isEmpty {
      content.situation = situation
      // 訳し直しの「@」と同じく、送れるときだけ直近の状況に残す
      if startDecision.allowsCloudTransmission {
        sender.rememberSituation(situation)
        content.recentSituations = sender.preferences().recentSituations
      }
    }
    active = makeActive(.typed, content: content, startDecision: startDecision)
    startTranslation()
    return true
  }

  /// 左の一覧の履歴を開き直す（TRN-12）。送らずに保存した訳案を出す。置き換え先がないため、コピーだけ使える
  func openHistory(_ id: UUID) {
    guard isWindowOpen, let entry = historyEntries.first(where: { $0.id == id }) else { return }
    // 一覧を読んだ後に履歴を全部消していれば、消した行を開き直して保存し直さないよう、開かずに読み直す
    guard let listGeneration = historyEntriesGeneration,
      listGeneration == history.currentGeneration()
    else {
      reloadHistory()
      return
    }
    settleFollowUp(showsPanel: false)
    // 履歴への書き込み（止めて届いた分・訳し直した版・続きの質問）をまだ一覧に読み込んでいなければ、
    // 書き込みと読み直しを待ってから、読み直した一覧の行で開く（別の件を経由して開き直したときも同じ）。
    // 保存を断られた・失敗したときは保存済みの行を出す。待つ間は今の画面のまま
    guard historyEntriesReflectsWrites >= historyWritesRequested else {
      pendingHistoryOpen = (id, generation)
      // 書き込みは終わったのに一覧が古いまま（読み直しに失敗した後など）なら、押したときに読み直す
      if historyWritesFinished >= historyWritesRequested { reloadHistory() }
      return
    }
    pendingHistoryOpen = nil
    stopTranslation()
    stopSpeaking()
    generation += 1
    let target = TextLanguage(rawValue: entry.target)
    let candidates = entry.candidates.compactMap { candidate in
      TranslationTone(rawValue: candidate.tone).map {
        TranslationCandidate(tone: $0, text: candidate.text)
      }
    }
    let preferences = sender.preferences()
    var content = TranslationPanelContent(
      source: entry.source, sourceLanguage: entry.sourceLanguage.map(TextLanguage.init(rawValue:)),
      target: target, candidates: candidates, note: entry.note,
      selectedTone: candidates.first?.tone,
      phase: candidates.isEmpty ? .problem(.failed) : .finished,
      canSpeak: TranslationPageLink(entry.source) == nil && speaker.canSpeak(target),
      recentSituations: preferences.recentSituations)
    content.canReplace = false
    content.sourceKind = .history
    content.keyPhrases = entry.keyPhrases.compactMap(TranslationKeyPhrase.init(history:))
    content.keyPhrasesExpanded = preferences.keyPhrasesExpanded
    content.followUps = entry.followUps.map {
      TranslationFollowUpTurn(question: $0.question, answer: $0.answer, state: .finished)
    }
    // 開き直した後に言い直す・訳す先を変えたときは、送る直前の前面で判定し、同じ件を保存し直す
    // 同じ原文の別の履歴へ切り替えても、前の翻訳の原文・状況の編集を残さない
    presenter.endEditing()
    active = makeActive(
      .history, content: content, startDecision: selection.currentFocus().decision,
      historyID: entry.id, startedAt: entry.createdAt,
      // 照合した一覧の世代を保存まで引き継ぐ（照合の後に全部消していれば、保存層が書き込みを断る）
      historyGeneration: listGeneration)
    presenter.showPanel(content)
    showHistoryList()
  }

  /// 左の一覧の履歴を1件消す（TRN-12）。開いている件なら、空の状態に戻す。
  ///
  /// 削除は履歴への書き込みと同じ順に積む。先に積んだ同じ件の保存は書き込ませ、その後で消す
  /// （消せなかったときに、保存した新しい版を失わない）。消した件は、この後の保存でも積まない。
  /// 消してから `historyUndoDelay` の間は、消した件の写しを持ち、「元に戻す」で書き直せる
  /// （保存層からはすぐ消すため、消した直後にアプリを終了しても戻らない）
  func deleteHistory(_ id: UUID) {
    guard isWindowOpen else { return }
    // 前に消した件は、別の件を消したら元に戻せなくなる
    undoableDeletion?.expiry.cancel()
    undoableDeletion = nil
    let removed = historyEntries.first { $0.id == id }
    let deleteGeneration = history.currentGeneration()
    // 「元に戻す」で書き直す写しと、その中身を読んだときの全削除の世代（全部消す前に読んだ写しは書き直させない）。
    // 開いている件は、届いた回答を含む今の中身から作る。ただし、訳し終えていて、履歴に残してよいと判定され、
    // 保存を断られていない件だけ（履歴をオフにしていた間の会話・途中までの訳案は書き直さない）。ほかは一覧の写しを使う
    let current = active.flatMap {
      translation -> (TranslationHistoryEntry, InputHistoryRemovalGate.Generation)? in
      guard translation.historyID == id, translation.content.phase == .finished,
        translation.startDecision.allowsHistory, !refusedHistoryIDs.contains(id),
        let entry = historyEntry(of: translation)
      else { return nil }
      return (entry, translation.historyGeneration)
    }
    let undoSource =
      current ?? historyEntriesGeneration.flatMap { generation in removed.map { ($0, generation) } }
    if pendingHistoryOpen?.id == id { pendingHistoryOpen = nil }
    if active?.historyID == id {
      // 書き込みを待って開こうとしていた別の件は、空の状態にした後も待ち続ける
      let pendingID = pendingHistoryOpen?.id
      // 消す印を付ける前に空の状態にする。回答の途中なら届いた分の保存を積み、その後に削除を積む
      // （消せなかったときに、届いた回答を失わない）
      startNew()
      if let pendingID { pendingHistoryOpen = (pendingID, generation) }
    }
    deletedHistoryIDs.insert(id)
    historyEntries.removeAll { $0.id == id }
    if let (undoEntry, undoGeneration) = undoSource, undoGeneration == deleteGeneration {
      let delay = historyUndoDelay
      let expiry = Task { [weak self] in
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled else { return }
        self?.undoableDeletion = nil
        self?.showHistoryList()
      }
      undoableDeletion = (undoEntry, undoGeneration, expiry)
    }
    showHistoryList()
    let previous = historyWrite
    let history = history
    historyWritesRequested += 1
    historyWrite = Task { [weak self] in
      await previous?.value
      let succeeded = await history.remove(id)
      // 書き込めなければ消した印を外し、更新の新しい順の位置に戻す（消えたように見せたまま残さない。もう一度消せる）。
      // 読み直しに失敗しても戻したまま残る。読み直せたら保存層の一覧（期限切れ・全部消した後を含む）に従う
      if !succeeded, let self {
        deletedHistoryIDs.remove(id)
        // 消せずに一覧へ戻すため、「元に戻す」は出さない
        if undoableDeletion?.entry.id == id {
          undoableDeletion?.expiry.cancel()
          undoableDeletion = nil
        }
        if let entry = removed, history.currentGeneration() == deleteGeneration,
          !historyEntries.contains(where: { $0.id == id })
        {
          // 同じ更新時刻の中では、最後に読めた一覧での前後に従う（読んだ後に書いた行は前に来る）
          let rank = { (id: UUID) in self.historyOrder[id] ?? -1 }
          let index =
            historyEntries.firstIndex {
              $0.updatedAt < entry.updatedAt
                || ($0.updatedAt == entry.updatedAt && rank($0.id) > rank(entry.id))
            } ?? historyEntries.count
          historyEntries.insert(entry, at: index)
          showHistoryList()
        }
      }
      self?.historyWritesFinished += 1
      self?.reloadHistory()
    }
  }

  /// 直前に消した履歴を書き直して一覧に戻す（消してから `historyUndoDelay` の間だけ）。
  /// 消した後に設定画面で履歴を全部消した・履歴をオフにしたときは、保存層が書き直さない
  func undoDeleteHistory() {
    guard let undoable = undoableDeletion else { return }
    undoable.expiry.cancel()
    undoableDeletion = nil
    // 消した後に全部消していれば、一覧にも戻さない
    guard undoable.generation == history.currentGeneration() else {
      showHistoryList()
      return
    }
    let entry = undoable.entry
    deletedHistoryIDs.remove(entry.id)
    // 保存層は書き直した時刻で残すため、一覧でも先頭に戻す（読み直しで位置が跳ばない）
    historyEntries.removeAll { $0.id == entry.id }
    historyEntries.insert(entry, at: 0)
    showHistoryList()
    let previous = historyWrite
    let history = history
    let generation = undoable.generation
    // 一度保存した件を書き直すだけのため、保存したときの判定（履歴に残してよい）を引き継ぐ
    let decision = SensitiveInputPolicy().decide(
      SensitiveInputContext(secureField: .off, secureEventInput: .off, app: Self.restoringApp))
    historyWritesRequested += 1
    historyWrite = Task { [weak self] in
      await previous?.value
      await history.record(entry, startDecision: decision, generation: generation)
      self?.historyWritesFinished += 1
      self?.reloadHistory()
    }
  }

  /// 元に戻すときの判定に渡すアプリの名前（機密・除外の一覧を使わない判定のため、どのアプリとも照合しない）
  private static let restoringApp = "utter.translation.history.restore"

  /// 設定画面で履歴を全部消した・設定が変わったときに、一覧を読み直す
  func reloadHistory() {
    guard isWindowOpen else { return }
    historyLoad?.cancel()
    historyLoadNumber += 1
    let number = historyLoadNumber
    let history = history
    let loadGeneration = history.currentGeneration()
    let reflectsWrites = historyWritesFinished
    historyLoad = Task { [weak self] in
      let loaded = history.isEnabled ? await history.entries() : []
      guard let self, number == historyLoadNumber, isWindowOpen, !Task.isCancelled else { return }
      guard let entries = loaded else {
        // 読めなければ、いまの一覧（消せずに戻した件を含む）を残す。読んだ後に全部消していれば空にする
        if historyEntriesGeneration != history.currentGeneration() {
          historyEntries = []
          showHistoryList()
        }
        return
      }
      // 削除を保存層に書く前に読んだ一覧でも、消した件を戻さない
      historyEntries = entries.filter { !deletedHistoryIDs.contains($0.id) }
      historyOrder = Dictionary(
        entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
      historyEntriesGeneration = loadGeneration
      historyEntriesReflectsWrites = reflectsWrites
      // 消した後に全部消していれば、「元に戻す」は出さない
      if let undoable = undoableDeletion, undoable.generation != loadGeneration {
        undoable.expiry.cancel()
        undoableDeletion = nil
      }
      showHistoryList()
      // 書き込みを待っていた履歴を、読み直した一覧で開く
      if let pending = pendingHistoryOpen, pending.generation == generation,
        reflectsWrites >= historyWritesRequested
      {
        openHistory(pending.id)
      }
    }
  }

  /// 設定が変わったとき。履歴のオン・オフが変わっていれば一覧を読み直す
  func historySettingsChanged() {
    // 履歴をオフにしたら、今の翻訳（回答を待っている質問を含む）はオンに戻しても後から保存しない
    if !history.isEnabled, let active { refusedHistoryIDs.insert(active.historyID) }
    guard isWindowOpen, history.isEnabled != shownHistoryEnabled else { return }
    reloadHistory()
  }

  private func showHistoryList() {
    guard isWindowOpen else { return }
    let isEnabled = history.isEnabled
    shownHistoryEnabled = isEnabled
    presenter.showHistory(
      TranslationHistoryList(
        isEnabled: isEnabled,
        items: historyEntries.map {
          TranslationHistoryList.Item(id: $0.id, title: Self.historyTitle(of: $0.source))
        },
        selectedID: active.flatMap { active in
          historyEntries.contains { $0.id == active.historyID } ? active.historyID : nil
        },
        canUndoDeletion: undoableDeletion != nil))
  }

  /// 一覧の見出し。原文の最初の行を、長ければ切る
  static func historyTitle(of source: String) -> String {
    let line =
      source.split(whereSeparator: \.isNewline).first.map(String.init)?
      .trimmingCharacters(in: .whitespaces) ?? ""
    let limit = 40
    return line.count > limit ? String(line.prefix(limit)) + "…" : line
  }

  private func reloadUsage() {
    usageLoad?.cancel()
    let usage = usage
    usageLoad = Task { [weak self] in
      let text = await usage.monthlyCostText()
      guard let self, isWindowOpen, !Task.isCancelled else { return }
      presenter.showUsage(text)
    }
  }

  /// 訳案が届き終わった翻訳を履歴に保存する（TRN-12）。機密・無効・全削除の判定は保存層が書き込みの中で行う
  private func recordHistory() {
    // 添削（TRN-14）は訳ではないため、翻訳の履歴に残さない
    guard let translation = active, translation.content.phase == .finished,
      !translation.content.isProofread, !translation.content.isConversation,
      !refusedHistoryIDs.contains(translation.historyID),
      !deletedHistoryIDs.contains(translation.historyID)
    else { return }
    // 履歴がオフなら保存せず、オンに戻しても後から保存しない（オフの間の会話を遡って保存しない）
    guard history.isEnabled else {
      refusedHistoryIDs.insert(translation.historyID)
      return
    }
    guard let entry = historyEntry(of: translation) else { return }
    let previous = historyWrite
    let history = history
    let decision = translation.startDecision
    let generation = translation.historyGeneration
    historyWritesRequested += 1
    historyWrite = Task { [weak self] in
      await previous?.value
      // 先に積んだ同じ翻訳の書き込みが履歴オフで断られていれば、後の書き込みもしない（オンに戻っていても）。
      // 積んだ後に左の一覧で消した件は、後に積んだ削除が消す
      if self?.refusedHistoryIDs.contains(entry.id) == true {
        self?.historyWritesFinished += 1
        self?.reloadHistory()
        return
      }
      let skipped = await history.record(entry, startDecision: decision, generation: generation)
      // 書き込みの時点で履歴がオフで断られたら、オンに戻しても後から保存しない
      if skipped == .disabled { self?.refusedHistoryIDs.insert(entry.id) }
      self?.historyWritesFinished += 1
      self?.reloadHistory()
    }
  }

  /// 今の翻訳を履歴に保存する形にする。訳案が届いていなければ `nil`
  private func historyEntry(of translation: ActiveTranslation) -> TranslationHistoryEntry? {
    let candidates = translation.content.completedCandidates
    guard !candidates.isEmpty else { return nil }
    return TranslationHistoryEntry(
      id: translation.historyID, createdAt: translation.startedAt, updatedAt: now(),
      source: translation.content.source,
      sourceLanguage: translation.content.sourceLanguage?.rawValue,
      target: translation.content.target.rawValue,
      candidates: candidates.map { .init(tone: $0.tone.rawValue, text: $0.text) },
      note: translation.content.note,
      keyPhrases: translation.content.keyPhrases.map(\.historyEntry),
      // 続きの質問は、回答の一部でも届いたものだけ残す（TRN-17）
      followUps: translation.content.followUps.filter(\.isExchange).map {
        .init(question: $0.question, answer: $0.answer)
      })
  }

  /// 履歴の保存・読み込み・使用量の読み込みが終わるまで待つ（テスト用）
  func waitForHistory() async {
    await historyWrite?.value
    await historyLoad?.value
    await usageLoad?.value
  }

  /// 選択を読めなかったときの通知。気軽に聞くから渡されたときは、選択が変わった・読めなかったことを、添えたときと違うとして出す
  private static func notice(
    for failure: SelectionCaptureFailure, handoff: TranslationHandoff?
  ) -> TranslationNotice {
    guard handoff != nil else { return .couldNotStart(failure) }
    switch failure {
    case .accessibilityNotTrusted, .sensitiveInput: return .couldNotStart(failure)
    case .targetMissing, .noSelection, .selectionUnreadable: return .selectionChangedSinceAsk
    }
  }

  /// URL 翻訳（TRN-19）の訳す先。パネルで直前に選んだ言語があればそれを、なければ訳す先の既定
  /// （日本語以外の原文の訳す先）にする。リンクには原文の言語がないため、原文の言語では決めない
  static func pageTarget(_ preferences: TranslationPreferences) -> TextLanguage {
    TextLanguage(rawValue: preferences.lastTarget ?? preferences.defaultTarget)
  }

  /// 訳す先の初期値。パネルで直前に選んだ言語があればそれを使う。原文がその言語なら、原文の言語で決める
  /// （日本語なら「日本語を選んだときの訳す先」、ほかは「訳す先の既定」）
  static func initialTarget(
    for source: DetectedLanguage, preferences: TranslationPreferences
  ) -> TextLanguage {
    if let last = preferences.lastTarget.map(TextLanguage.init(rawValue:)),
      !TranslationLanguageCheck.isAlreadyInTarget(source, target: last)
    {
      return last
    }
    return TranslationLanguageCheck.isAlreadyInTarget(source, target: .japanese)
      ? TextLanguage(rawValue: preferences.targetForJapanese)
      : TextLanguage(rawValue: preferences.defaultTarget)
  }

  // MARK: - 送信

  /// 訳す先を選び直して訳し直す（例外7 の「別の言語を選ぶ」）。選んだ言語は次回の初期値にする。
  /// 空の状態では送らず、次に打った文を訳す先にする
  func chooseTarget(_ language: TextLanguage) {
    // 回答の途中なら、停止ボタンと同じく止めて届いた分を残し、訳す先を変える前の版で履歴に保存する
    settleFollowUp(showsPanel: false)
    guard var translation = active else {
      guard isWindowOpen else { return }
      sender.rememberTarget(language)
      chosenEmptyTarget = language
      presenter.showEmpty(target: language, keepsSituation: true)
      return
    }
    // 添削の結果で、出している言語（原文と同じ言語）を選び直しても何もしない（訳す先と同じ言語では訳せないため）
    // 原文の言語を判定できていないときは、出している言語は仮のものなので、そのまま訳す
    if translation.content.isProofread, language == translation.content.sourceLanguage { return }
    sender.rememberTarget(language)
    translation.content.target = language
    // 添削の結果から訳す先を選んだら、同じ原文を訳す
    translation.content.isProofread = false
    translation.content.canSpeak = !translation.content.isPage && speaker.canSpeak(language)
    active = translation
    startTranslation()
  }

  /// 訳案を得られなかったときに、同じ原文・同じ訳す先でもう一度送る（例外10。利用者の操作だけで送り直す）
  func retry() {
    guard let translation = active, case .problem(let problem) = translation.content.phase,
      problem.canRetry
    else { return }
    startTranslation()
  }

  /// 前の送信を止め、訳案を消して送る
  /// - Parameter pageConfirmed: URL 翻訳（TRN-19）の初めての確認を、いま済ませたか。確認の保存に失敗しても、この1回は送る
  private func startTranslation(pageConfirmed: Bool = false) {
    guard var translation = active else { return }
    stopTranslation()
    stopSpeaking()
    translation.content.speakingTone = nil
    translation.content.candidates = []
    translation.content.inProgress = nil
    translation.content.note = nil
    translation.content.keyPhrases = []
    translation.content.readings = [:]
    translation.content.selectedTone = nil
    translation.content.phase = .translating
    translation.content.adjustment = nil
    translation.content.backTranslation = nil
    translation.content.plain = nil
    translation.content.conversationReply = nil
    translation.content.pageContinuationBase = nil
    translation.content.resultTab = .translation
    // 続きの質問は前の訳案についてのものなので、訳し直すと消す（新しい訳案で聞き直す）
    translation.content.followUps = []
    // 訳し直した訳案は、同じトーンでも置き換えられるようにする。元に戻す先（`committed`）は残す
    translation.content.replacedTone = nil
    candidateGeneration += 1
    // リンクのページを読ませるのを初めて使うときは、確かめるまで送らない（TRN-19）
    if translation.content.isPage, !pageConfirmed, !sender.preferences().pageReadingConfirmed {
      translation.content.phase = .confirmingPage
      // 確かめている間に前の送信の書き込みを待って開こうとしていた履歴は開かない
      pendingHistoryOpen = nil
      requestNumber += 1
      active = translation
      presenter.showPanel(translation.content)
      return
    }
    active = translation
    presenter.showPanel(translation.content)
    let kind: TranslationRequest.Kind =
      if translation.content.isPage {
        .readPage
      } else if translation.content.isProofread {
        .proofread
      } else if translation.content.isConversation {
        .conversation
      } else {
        .translate
      }
    startRequest(kind)
  }

  /// URL 翻訳（TRN-19）の初めての確認で「読みに行く」を選んだ。次からは確かめずに送り、この1回を送る
  func confirmPageReading() {
    guard let translation = active, translation.content.phase == .confirmingPage else { return }
    sender.rememberPageReadingConfirmed()
    startTranslation(pageConfirmed: true)
  }

  /// URL 翻訳（TRN-19）の訳が応答の上限で切れたときに、続きを1回訳す。届いた続きは今の訳の後につなげる。
  /// 失敗したら今の訳を残し、もう一度押せるようにする（利用者の操作だけで送り直す, TRN-07）
  func continuePage() {
    guard var translation = active, translation.content.canContinuePage,
      let base = translation.content.completedCandidates.first?.text
    else { return }
    translation.content.pageContinuationBase = base
    // 注記（途中までの訳・本文を読み切れていない見込み）は、続きが届き終わるまで残す。前の失敗の注記は外す
    translation.content.note = Self.removingContinuationFailure(translation.content.note)
    translation.content.phase = .translating
    active = translation
    presenter.showPanel(translation.content)
    startRequest(.readPage)
  }

  /// 訳している途中で中断する（Esc ×2, TRN-14）。送信を止め、届いた分は捨てて履歴にも残さず、「もう一度」で送り直せる形にする
  func cancelTranslation() {
    guard var translation = active, translation.content.canCancelTranslation else { return }
    // テストが、中断した送信の後始末（遅れて届いた分を捨てる）まで待てるように持っておく
    cancelledTranslationTask = translationTask
    stopTranslation()
    // 止めたあとに遅れて届いた分を出さない
    requestNumber += 1
    // 会話への返信の訳だけを止める。会話の訳は残し、返信の欄に理由を出す（もう一度押せば送り直せる）。
    // 会話の訳の読み上げは止めない
    if translation.content.conversationReply?.isRunning == true {
      translation.content.conversationReply?.text = nil
      translation.content.conversationReply?.problem = .cancelled
      active = translation
      presenter.showPanel(translation.content)
      AppLog.translation.notice("会話への返信の訳を中断しました")
      return
    }
    stopSpeaking()
    translation.content.candidates = []
    translation.content.inProgress = nil
    translation.content.note = nil
    translation.content.keyPhrases = []
    translation.content.readings = [:]
    translation.content.selectedTone = nil
    translation.content.plain = nil
    translation.content.speakingTone = nil
    translation.content.phase = .problem(.cancelled)
    active = translation
    presenter.showPanel(translation.content)
    AppLog.translation.notice("翻訳を中断しました")
  }

  /// 続きの訳を前回までの訳の後につなげる。続きが空なら前回までの訳のまま。
  /// 応答の上限は段落の途中で当たることが多いため、前回の訳が文の終わり（句点など）・行の区切りの記号で
  /// 終わっているときだけ段落を空ける。文の途中なら、英字どうしは空白1つで、ほかはそのままつなぐ
  static func joinedPage(_ base: String, _ continuation: String) -> String {
    let continuation = continuation.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !continuation.isEmpty else { return base }
    let base = base.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let last = base.last, let first = continuation.first else { return base + continuation }
    let separator: String
    if "。．.!?！？」』)）|`:：".contains(last) {
      separator = "\n\n"
    } else if last.isASCII, last.isLetter || last.isNumber || last == ",",
      first.isASCII, first.isLetter || first.isNumber
    {
      separator = " "
    } else {
      separator = ""
    }
    return base + separator + continuation
  }

  /// 前の送信を止めて、新しい番号で1回送る
  private func startRequest(_ kind: TranslationRequest.Kind) {
    // 書き込みを待って開こうとしていた履歴は開かない（今の画面で訳し直しなどを始めた）
    pendingHistoryOpen = nil
    stopTranslation()
    requestNumber += 1
    let number = requestNumber
    AppLog.translation.notice(
      "翻訳を送ります: 種類=\(kind.logName, privacy: .public) 番号=\(number, privacy: .public) 原文=\(self.active?.content.source.count ?? 0, privacy: .public)文字 ページ=\(self.active?.content.isPage ?? false, privacy: .public)"
    )
    translationTask = Task { [weak self] in
      await self?.send(kind, number: number)
    }
  }

  /// 進行中の送信が終わるまで待つ（テストで、訳案が届き終わった後を確かめるのに使う）
  func waitForTranslation() async {
    await cancelledTranslationTask?.value
    await translationTask?.value
  }

  private func stopTranslation() {
    translationTask?.cancel()
    translationTask = nil
  }

  /// 1回送り、届いたものを種類ごとにパネルへ出す。失敗しても送り直さない（TRN-07）
  private func send(_ kind: TranslationRequest.Kind, number: Int) async {
    guard let translation = active else { return }
    let captured = translation.selection
    let preferences = sender.preferences()
    // 打った文・履歴の翻訳では前面のアプリの文体を添えない（選んだ文のアプリがないため）
    let context = await sender.context(forApp: captured?.app)
    guard isCurrent(number) else { return }
    // 最初の翻訳は自然な訳1案だけを求める（ていねい・カジュアルなどは訳案の下の言い直しで求める, TRN-03・06）。
    // 言い直しは前の訳案と同じトーンで求める（前の版の履歴を開き直した、複数のトーンの訳案も言い直せる）
    let tones: [TranslationTone] =
      if case .adjust(let previous, _) = kind { previous.map(\.tone) } else { [.natural] }
    // 状況は訳し方の指示のため、訳す・言い直す・わかりやすくするときだけ添える（戻し訳は直訳寄りに戻すだけ）
    // URL 翻訳（TRN-19）はページを全文訳するだけで、状況・文体・キーフレーズ・ヨミガナは使わない
    let isPage = kind == .readPage
    // 会話の返信は、利用者が書いた返信を原文として、会話の相手の言語に訳す
    let reply: TranslationConversationReplyState? =
      if case .conversationReply = kind { translation.content.conversationReply } else { nil }
    if case .conversationReply = kind, reply == nil { return }
    let requestSource = reply?.draft ?? translation.content.source
    let requestSourceLanguage: TextLanguage? =
      if let reply, case .language(let language) = detector.detect(reply.draft) {
        language
      } else if reply != nil {
        nil
      } else {
        translation.content.sourceLanguage
      }
    let requestTarget = reply?.target ?? translation.content.target
    let situation: String? =
      switch kind {
      case .backTranslate, .readPage: nil
      default: translation.content.situation
      }
    let request = TranslationRequest(
      source: requestSource, sourceLanguage: requestSourceLanguage,
      targetLanguage: requestTarget, tones: tones,
      style: preferences.usesAppStyle && !isPage ? context.style : nil,
      // URL 翻訳ではリンクだけを送り、辞書語も添えない（TRN-19）
      dictionaryTerms: isPage ? [] : context.dictionaryTerms, situation: situation, kind: kind,
      // 最初の翻訳だけで求める（言い直し・戻し訳では `TranslationRequest` が求めない）
      includesKeyPhrases: preferences.showsKeyPhrases && !isPage,
      // 調整パネルの値（TRN-16）は、送るときの保存済みの値を使う。ヨミガナは訳す先が日本語のときだけ `TranslationRequest` が求める
      translationStyle: TranslationStyle(preferences.style),
      includesReadings: preferences.reading != .hidden && !isPage,
      pageContinuation: isPage ? translation.content.pageContinuationBase : nil,
      // 文体（TRN-14）は訳す・言い直すときだけ `TranslationRequest` が添える。日本語のときだけ使う文体は、訳す先が日本語のときだけ
      writingStyle: translation.content.writingStyle.flatMap {
        $0.applies(to: requestTarget) ? $0.instruction : nil
      })
    let reading = preferences.reading
    if let issue = request.issue {
      fail(number, kind, TranslationProblem(.request(issue)))
      return
    }
    // 送る前と送る直前に、選択を読んだ入力欄と開始時の前面アプリで判定し直す（7章）。
    // 打った文・履歴の翻訳は、その時点の前面（フォーカス中の要素と前面アプリ）で判定する
    // 中断などで今の送信でなくなったときは、費用の記録を終えてから今月の推定費用を読み直す
    // （今の送信は、届き終えた後に下で読み直す）
    let start = await sender.send(
      request, sensitivity: sendSensitivity(translation.judgedSelection),
      didRecord: { [weak self] in
        guard let self, requestNumber != number else { return }
        reloadUsage()
      })
    guard isCurrent(number) else { return }
    let events: StoppableAsyncStream<TranslationEvent>
    switch start {
    case .unavailable(.sensitiveInput)
    where translation.judgedSelection == nil
      && selection.currentFocus().decision.primaryReason == .undetermined:
      fail(number, kind, .undeterminedFocus)
      return
    case .unavailable(let problem):
      fail(number, kind, problem)
      return
    case .started(let stream):
      events = stream
    }
    var ended = false
    for await event in events {
      guard isCurrent(number) else { return }
      switch event {
      case .partial(let draft):
        receive(draft, kind, number)
      case .finished(let result):
        complete(result, kind, number, reading: reading)
        ended = true
      case .failed(let failure):
        fail(number, kind, TranslationProblem(failure))
        ended = true
      }
    }
    guard isCurrent(number) else { return }
    // 並びは費用の記録（予算の確定と統計）を終えてから閉じるため、ここで今月の推定費用を読み直す
    reloadUsage()
    // 終わりの知らせがないまま閉じた
    if !ended { fail(number, kind, .failed) }
  }

  /// 届いている途中の訳案・戻し訳を出す
  private func receive(_ draft: TranslationDraft, _ kind: TranslationRequest.Kind, _ number: Int) {
    update(number) { content in
      switch kind {
      case .conversationReply:
        content.conversationReply?.text = draft.candidates.first?.text
      case .translate, .readPage, .proofread, .conversation:
        if let base = content.pageContinuationBase {
          // 続きの訳は、前回までの訳の後につなげて出す
          content.candidates = [
            TranslationCandidate(
              tone: .natural, text: Self.joinedPage(base, draft.candidates.first?.text ?? ""))
          ]
          content.inProgress = draft.inProgress.map { _ in .natural }
          return
        }
        content.candidates = draft.candidates
        content.inProgress = draft.inProgress
        content.note = draft.note
        if content.selectedTone == nil {
          content.selectedTone = content.completedCandidates.first?.tone
        }
      case .adjust:
        content.adjustment?.candidates = draft.candidates
        content.adjustment?.inProgress = draft.inProgress
      case .backTranslate:
        content.backTranslation?.text = draft.backTranslation
      case .simplify:
        content.plain?.text = draft.plain
      }
    }
  }

  /// 全体が届いて検証を通ったものを出す
  private func complete(
    _ result: TranslationResult, _ kind: TranslationRequest.Kind, _ number: Int,
    reading: TranslationReadingChoice
  ) {
    AppLog.translation.notice(
      "翻訳を受け取りました: 種類=\(kind.logName, privacy: .public) 番号=\(number, privacy: .public) 訳案=\(result.candidates.count, privacy: .public)件 キーフレーズ=\(result.keyPhrases.count, privacy: .public)件"
    )
    // ヨミガナは送ったときの表記（ひらがな・カタカナ）で出す
    let readings = result.readings.compactMapValues(reading.display)
    // 続きを頼んで、訳ではなく返事（断った・聞き返したなど）が返ったら、訳につながずに続きの失敗として出す
    // （前回までの訳を残し、もう一度押せる）
    if kind == .readPage, active?.content.pageContinuationBase != nil,
      result.note == TranslationPageLimits.replyNote
    {
      fail(number, kind, .failed)
      return
    }
    switch kind {
    case .conversationReply:
      guard let text = result.candidates.first?.text, !text.allSatisfy(\.isWhitespace) else {
        fail(number, kind, .failed)
        return
      }
      update(number) { content in
        content.conversationReply?.text = text
        content.conversationReply?.isFinished = true
      }
    case .translate, .readPage, .proofread, .conversation:
      update(number) { content in
        let continued = content.pageContinuationBase != nil
        let previousNote = content.note
        if let base = content.pageContinuationBase {
          content.candidates = [
            TranslationCandidate(
              tone: .natural,
              text: Self.joinedPage(base, result.candidates.first?.text ?? ""))
          ]
          content.pageContinuationBase = nil
        } else {
          content.candidates = result.candidates
        }
        content.inProgress = nil
        content.note = result.note
        // 続きでは、前に読み切れていない見込みだったことを引き継ぐ（続きは同じ上限で同じページを読むため）
        if continued, previousNote?.contains(TranslationPageLimits.contentLimitedNote) == true,
          content.note?.contains(TranslationPageLimits.contentLimitedNote) != true
        {
          content.note = [content.note, TranslationPageLimits.contentLimitedNote]
            .compactMap { $0 }.joined(separator: "\n")
        }
        content.keyPhrases = result.keyPhrases
        content.readings = readings
        if content.selectedCandidate == nil {
          content.selectedTone = result.candidates.first?.tone
        }
        content.phase = .finished
      }
      // 会話を訳す・返信を訳す（TRN-14）は、ほかの人のやり取りを含むため翻訳の履歴に残さない
      switch kind {
      case .conversation, .conversationReply: break
      default: recordHistory()
      }
    case .adjust:
      guard isCurrent(number) else { return }
      // 読み上げている前の訳案は言い直しで消えるので止める
      if active?.content.speakingTone != nil { stopSpeaking() }
      candidateGeneration += 1
      update(number) { content in
        content.candidates = result.candidates
        content.inProgress = nil
        content.note = result.note
        content.adjustment = nil
        // わかりやすくは前の訳案を書き直したものなので消し、言い直した訳案を出す
        content.plain = nil
        content.resultTab = .translation
        content.readings = readings
        content.speakingTone = nil
        // 言い直した訳案は、同じトーンでも置き換えられるようにする
        content.replacedTone = nil
        if content.selectedCandidate == nil {
          content.selectedTone = result.candidates.first?.tone
        }
      }
      recordHistory()
    case .backTranslate:
      guard let text = result.backTranslation, !text.allSatisfy(\.isWhitespace) else {
        fail(number, kind, .failed)
        return
      }
      update(number) { content in
        content.backTranslation?.text = text
        content.backTranslation?.isFinished = true
      }
    case .simplify:
      guard let text = result.plain, !text.allSatisfy(\.isWhitespace) else {
        fail(number, kind, .failed)
        return
      }
      update(number) { content in
        content.plain?.text = text
        content.plain?.isFinished = true
      }
    }
  }

  /// 送らなかった・得られなかった理由を出す。`problem` が `nil` なのは、原文がすでに訳す先の言語のとき
  private func fail(
    _ number: Int, _ kind: TranslationRequest.Kind, _ problem: TranslationProblem?
  ) {
    AppLog.translation.notice(
      "翻訳を出せませんでした: 種類=\(kind.logName, privacy: .public) 番号=\(number, privacy: .public) 理由=\(problem.map { AppLog.label($0) } ?? "alreadyInTarget", privacy: .public) 今の送信=\(self.isCurrent(number), privacy: .public)"
    )
    guard isCurrent(number) else { return }
    switch kind {
    case .readPage where active?.content.pageContinuationBase != nil:
      // 続きを訳せなかった。前回までの訳と注記を残し、理由を添える（送り直せる失敗なら、もう一度押せる）
      update(number) { content in
        if let base = content.pageContinuationBase {
          content.candidates = [TranslationCandidate(tone: .natural, text: base)]
        }
        content.pageContinuationBase = nil
        content.inProgress = nil
        let reason =
          problem.map {
            $0 == .failed
              ? Self.continuationFailedNote : "続きを訳せませんでした。" + TranslationMessage.text(for: $0)
          }
          ?? Self.continuationFailedNote
        content.note = [Self.removingContinuationFailure(content.note), reason]
          .compactMap { $0 }.joined(separator: "\n")
        content.phase = .finished
      }
    case .conversationReply:
      // 会話の訳はそのまま残し、返信の訳の欄に理由を出す
      update(number) { content in
        content.conversationReply?.text = nil
        content.conversationReply?.problem = problem ?? .failed
      }
    case .translate, .readPage, .proofread, .conversation:
      // 失敗画面では訳案の行（止めるボタン）が隠れるので、出す前に読み上げを止める。
      stopSpeaking()
      update(number) { content in
        content.inProgress = nil
        content.speakingTone = nil
        content.phase = problem.map { .problem($0) } ?? .alreadyInTarget
      }
    case .adjust:
      // 前の訳案はそのまま残し、置き換え・コピーできるようにする
      update(number) { content in
        content.adjustment?.candidates = []
        content.adjustment?.inProgress = nil
        content.adjustment?.problem = problem ?? .failed
      }
    case .backTranslate:
      update(number) { $0.backTranslation?.problem = problem ?? .failed }
    case .simplify:
      update(number) { $0.plain?.problem = problem ?? .failed }
    }
  }

  /// 続きを訳せなかったときに添える注記
  static let continuationFailedNote = "続きを訳せませんでした。「続きを訳す」をもう一度押すと送り直します。"

  /// 注記から、前に続きを訳せなかった旨の行を外す
  static func removingContinuationFailure(_ note: String?) -> String? {
    let lines = (note ?? "").split(separator: "\n", omittingEmptySubsequences: false)
      .filter { !$0.hasPrefix("続きを訳せませんでした。") }
    let joined = lines.joined(separator: "\n")
    return joined.isEmpty ? nil : joined
  }

  /// 送る前と送る直前の入力先の判定。選んだ文は選択を読んだ入力欄と開始時の前面アプリで、
  /// 打った文・履歴の翻訳はその時点の前面（フォーカス中の要素と前面アプリ）で判定する（7章）
  private func sendSensitivity(_ captured: CapturedSelection?)
    -> @MainActor () -> SensitiveInputDecision
  {
    { [weak self] in
      // 判定できなければ送らない（7章）
      guard let self else { return SelectionReplacer.undeterminedDecision }
      guard let captured else { return selection.currentFocus().decision }
      return selection.sensitivity(of: captured.target, app: captured.app)
    }
  }

  private func isCurrent(_ number: Int) -> Bool {
    number == requestNumber && active != nil && !Task.isCancelled
  }

  private func update(_ number: Int, _ change: (inout TranslationPanelContent) -> Void) {
    guard isCurrent(number), var translation = active else { return }
    change(&translation.content)
    active = translation
    presenter.showPanel(translation.content)
  }

  // MARK: - 言い直す・戻し訳

  /// チップで言い直す（TRN-06）。前の訳案を材料に1回だけ送り、届き終わるまで前の訳案を残す（そこから置き換え・コピーできる）。
  /// 失敗しても送り直さない（チップを押し直すのが「もう一度」, TRN-07）
  func adjust(_ adjustment: TranslationAdjustment) {
    guard var translation = active, translation.content.canRephrase else { return }
    let previous = translation.content.completedCandidates
    translation.content.adjustment = TranslationAdjustmentState(adjustment: adjustment)
    translation.content.backTranslation = nil
    active = translation
    presenter.showPanel(translation.content)
    startRequest(.adjust(previous: previous, adjustment: adjustment))
  }

  /// 訳案の戻し訳を出す。その訳案の戻し訳を出していれば隠す（送っている途中なら止める）（TRN-06）
  func toggleBackTranslation(_ tone: TranslationTone) {
    guard var translation = active else { return }
    if let shown = translation.content.backTranslation, shown.tone == tone {
      if shown.isRunning {
        stopTranslation()
        requestNumber += 1
      }
      translation.content.backTranslation = nil
      active = translation
      presenter.showPanel(translation.content)
      return
    }
    guard translation.content.canRephrase,
      let candidate = translation.content.completedCandidates.first(where: { $0.tone == tone })
    else { return }
    translation.content.backTranslation = TranslationBackTranslationState(tone: tone)
    active = translation
    presenter.showPanel(translation.content)
    startRequest(.backTranslate(candidate))
  }

  /// 訳案のカードのタブを切り替える（TRN-18）。「わかりやすく」を初めて開いたとき・前に失敗していたときだけ、
  /// 選んでいる訳案を材料に1回だけ送る（TRN-07）。訳案が変わるまで、開き直しても送らない
  func selectResultTab(_ tab: TranslationResultTab) {
    guard var translation = active, translation.content.resultTab != tab || tab == .plain else {
      return
    }
    switch tab {
    case .translation:
      translation.content.resultTab = .translation
      active = translation
      presenter.showPanel(translation.content)
    case .plain:
      guard translation.content.canShowPlain,
        let candidate = translation.content.selectedCandidate
      else { return }
      translation.content.resultTab = .plain
      stopSpeaking()
      translation.content.speakingTone = nil
      if let plain = translation.content.plain, plain.problem == nil, plain.tone == candidate.tone {
        active = translation
        presenter.showPanel(translation.content)
        return
      }
      translation.content.plain = TranslationPlainState(tone: candidate.tone)
      active = translation
      presenter.showPanel(translation.content)
      startRequest(.simplify(candidate))
    }
  }

  // MARK: - 続きの質問

  /// 続きの質問（TRN-17）を送る。前の訳案（原文・届き終わった訳案・解説）と、この翻訳でのこれまでのやり取りを材料に1回だけ送り、
  /// 回答を届いた順にやり取りとして出す。送れない（訳案が届いていない・ほかに送っている・往復数の上限・空・文字数の上限）なら
  /// 送らずに `false`。送るときの確認（同意・API キー・予算・機密）は送信側が行い、送れなければやり取りに理由を出す
  @discardableResult
  func askFollowUp(_ text: String) -> Bool {
    // 履歴がオフの間に送った質問を含む会話は、オンに戻した後に回答が届いても保存しない
    if !history.isEnabled, let active { refusedHistoryIDs.insert(active.historyID) }
    // URL 翻訳（TRN-19）の訳には続きの質問を送らない
    guard var translation = active, translation.content.canFollowUp, !translation.content.isPage
    else { return false }
    // 書き込みを待って開こうとしていた履歴は開かない（今の画面で質問した）
    pendingHistoryOpen = nil
    let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty,
      question.count <= TranslationFollowUpLimits.maxQuestionCharacters
    else { return false }
    guard translation.content.canAskFollowUp else {
      // 往復数の上限（TRN-17）。送らずに、やり取りに理由を出す。打った質問は入力欄に残す（同じ質問を重ねて出さない）
      let reached = TranslationFollowUpTurn.State.failed(.followUpLimitReached)
      if translation.content.followUps.last.map({ $0.question != question || $0.state != reached })
        ?? true
      {
        translation.content.followUps.append(
          TranslationFollowUpTurn(question: question, state: reached))
        active = translation
        presenter.showPanel(translation.content)
      }
      return false
    }
    let request = TranslationFollowUpRequest(
      source: translation.content.source, sourceLanguage: translation.content.sourceLanguage,
      targetLanguage: translation.content.target,
      candidates: translation.content.completedCandidates, note: translation.content.note,
      // 送れなかった・得られなかったやり取りは添えない
      history: translation.content.followUps.filter(\.isExchange).map {
        TranslationFollowUpExchange(question: $0.question, answer: $0.answer)
      },
      question: question)
    let turn = TranslationFollowUpTurn(question: question)
    translation.content.followUps.append(turn)
    active = translation
    presenter.showPanel(translation.content)
    stopTranslation()
    requestNumber += 1
    let number = requestNumber
    translationTask = Task { [weak self] in
      await self?.sendFollowUp(request, turn: turn.id, number: number)
    }
    return true
  }

  /// 候補を押した（TRN-17）。その文を質問として送る
  @discardableResult
  func askFollowUp(_ suggestion: TranslationFollowUpSuggestion) -> Bool {
    askFollowUp(suggestion.question)
  }

  private func sendFollowUp(_ request: TranslationFollowUpRequest, turn: UUID, number: Int) async {
    guard let translation = active else { return }
    // 費用の記録を終えたら今月の推定費用を読み直す。止めたとき（この送信が今のものでなくなった後）も読み直す
    let start = await sender.sendFollowUp(
      request, sensitivity: sendSensitivity(translation.judgedSelection),
      didRecord: { [weak self] in self?.reloadUsage() })
    guard isCurrent(number) else { return }
    let events: StoppableAsyncStream<TranslationFollowUpEvent>
    switch start {
    case .unavailable(let problem):
      AppLog.translation.notice(
        "続きの質問を送りませんでした: 理由=\(AppLog.label(problem), privacy: .public)")
      updateTurn(turn, number) { $0.state = .failed(problem) }
      return
    case .started(let stream):
      events = stream
    }
    var ended = false
    for await event in events {
      guard isCurrent(number) else { return }
      switch event {
      case .partial(let text):
        updateTurn(turn, number) { $0.answer = text }
      case .finished(let answer):
        updateTurn(turn, number) {
          $0.answer = answer.text
          $0.state = .finished
        }
        recordHistory()
        ended = true
      case .failed(let failure):
        AppLog.translation.notice(
          "続きの質問の回答を得られませんでした: 理由=\(AppLog.label(TranslationProblem(failure)), privacy: .public)"
        )
        // 届いた分は残す
        updateTurn(turn, number) { $0.state = .failed(TranslationProblem(failure)) }
        recordHistoryIfAnswered(turn)
        ended = true
      }
    }
    // 止めたときは今の送信でないとして何もしない（今月の推定費用は `didRecord` で読み直す）
    guard isCurrent(number), !ended else { return }
    // 終わりの知らせがないまま閉じた
    updateTurn(turn, number) { $0.state = .failed(.failed) }
    recordHistoryIfAnswered(turn)
  }

  /// 失敗・停止した続きの質問の回答が一部でも届いていたときだけ、履歴に保存する（TRN-17）。
  /// 何も届いていなければ残すものがないため書き戻さない（保持期間を過ぎた行の更新時刻を延ばさない, TRN-12）
  private func recordHistoryIfAnswered(_ turn: UUID) {
    guard active?.content.followUps.first(where: { $0.id == turn })?.isExchange == true
    else { return }
    recordHistory()
  }

  private func updateTurn(
    _ id: UUID, _ number: Int, _ change: (inout TranslationFollowUpTurn) -> Void
  ) {
    update(number) { content in
      guard let index = content.followUps.firstIndex(where: { $0.id == id }) else { return }
      change(&content.followUps[index])
    }
  }

  /// 続きの質問の回答を止める（Esc・停止ボタン, TRN-17）。届いた分を残し、履歴に保存する。届いている途中でなければ何もしない
  func stopFollowUp() {
    settleFollowUp(showsPanel: true)
  }

  /// 回答の途中なら止め、届いた分を残して履歴に保存する。ウィンドウを閉じる・中身を替えるときは表示しない
  /// （閉じている途中のウィンドウを出し直さない）
  private func settleFollowUp(showsPanel: Bool) {
    guard var translation = active, translation.content.isAnsweringFollowUp,
      let last = translation.content.followUps.indices.last
    else { return }
    stopTranslation()
    // 止めた送信の続きを出さない
    requestNumber += 1
    translation.content.followUps[last].state = .stopped
    active = translation
    if showsPanel { presenter.showPanel(translation.content) }
    recordHistoryIfAnswered(translation.content.followUps[last].id)
  }

  /// 続きの質問の回答をコピーする（TRN-17）。置き換えには使わない。届いている途中・回答がなければ `false`
  @discardableResult
  func copyFollowUpAnswer(_ id: UUID) -> Bool {
    guard let turn = active?.content.followUps.first(where: { $0.id == id }), turn.canCopy
    else { return false }
    return presenter.copy(turn.answer)
  }

  // MARK: - 状況（@）

  /// 「@」で状況を決め、同じ原文で訳し直す（TRN-06）。前後の空白を除き、空なら状況を外す。
  ///
  /// 上限を超える状況は送らずに `false` を返す（TRN-09。画面で理由を出す）。送っている途中なら止めて送り直す（訳す先の切り替えと同じ）。
  /// 決めた状況は、開始時の入力欄と前面アプリで送ってよいときだけ直近の状況に保存する（機密・除外アプリで始めたときは保存しない）。
  /// 送るのは1回だけで、同意・予算・機密は送るときに確かめる（TRN-07）
  @discardableResult
  func applySituation(_ text: String) -> Bool {
    // URL 翻訳（TRN-19）では状況を使わない
    guard var translation = active, !translation.content.isPage else { return false }
    let situation = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !situation.isEmpty else {
      clearSituation()
      return true
    }
    guard situation.count <= TranslationLimits.maxSituationCharacters else { return false }
    // 回答の途中なら、停止ボタンと同じく止めて届いた分を残し、履歴に保存してから訳し直す
    settleFollowUp(showsPanel: false)
    translation = active ?? translation
    // 選択のない翻訳（打った文・開き直した履歴）は、今の前面ではなく翻訳を始めたときの判定で決める
    let decision =
      translation.judgedSelection.map(decision(of:))
      ?? translation.startDecision
    if decision.allowsCloudTransmission {
      sender.rememberSituation(situation)
      translation.content.recentSituations = sender.preferences().recentSituations
    }
    translation.content.situation = situation
    active = translation
    startTranslation()
    return true
  }

  /// 候補に出す直近の状況を、保存済みの値から読み直す（状況の入力欄を開くたびと、設定が変わったときに呼ぶ）。
  /// パネルを開いたまま設定で消した・ほかで足した直近の状況を、候補に反映する。決めた状況はそのまま残す
  func refreshRecentSituations() {
    guard var translation = active else { return }
    let recent = sender.preferences().recentSituations
    guard translation.content.recentSituations != recent else { return }
    translation.content.recentSituations = recent
    active = translation
    presenter.showPanel(translation.content)
  }

  /// 状況を外して、同じ原文で訳し直す（TRN-06）。状況を決めていなければ何もしない
  func clearSituation() {
    guard var translation = active, translation.content.situation != nil else { return }
    // 回答の途中なら、停止ボタンと同じく止めて届いた分を残し、履歴に保存してから訳し直す
    settleFollowUp(showsPanel: false)
    translation = active ?? translation
    translation.content.situation = nil
    active = translation
    startTranslation()
  }

  // MARK: - 文体を調整

  /// 文体を調整（TRN-14）の状態を保存し、入力画面と「文体を管理」に映す。送らない
  func setWritingStyles(_ settings: TranslationWritingStyleSettings) {
    sender.rememberWritingStyles(settings)
    presenter.showWritingStyles(sender.preferences().writingStyles)
  }

  // MARK: - 調整パネル

  /// 調整パネル（TRN-16）に出す、保存済みの値
  var adjustOptions: TranslationAdjustOptions {
    TranslationAdjustOptions(sender.preferences())
  }

  /// 調整パネルで選んだ値を保存し、パネルと下の入力欄に映す。次の翻訳から使い、いま出ている訳案は言い直さない（送らない）
  func setAdjustOptions(_ options: TranslationAdjustOptions) {
    sender.rememberAdjustOptions(options)
    presenter.showAdjustOptions(adjustOptions)
  }

  /// 保存済みの値を読み直してパネルに映す（調整パネルを開くときと、設定画面で変えたとき）
  func refreshAdjustOptions() {
    guard isWindowOpen else { return }
    presenter.showAdjustOptions(adjustOptions)
  }

  // MARK: - キーフレーズ

  /// キーフレーズのカードを開く・閉じる（TRN-15）。開閉は次の翻訳の初期値として覚える。送らない
  func toggleKeyPhrases() {
    guard var translation = active else { return }
    translation.content.keyPhrasesExpanded.toggle()
    sender.rememberKeyPhrasesExpanded(translation.content.keyPhrasesExpanded)
    active = translation
    presenter.showPanel(translation.content)
  }

  // MARK: - 選ぶ・コピー

  /// 次の訳案を選ぶ（Tab）。最後の次は最初に戻る
  func selectNext() {
    guard var translation = active else { return }
    let tones = translation.content.completedCandidates.map(\.tone)
    guard !tones.isEmpty else { return }
    let next =
      translation.content.selectedTone
      .flatMap { tones.firstIndex(of: $0) }
      .map { tones[($0 + 1) % tones.count] } ?? tones[0]
    translation.content.selectedTone = next
    Self.leavePlainIfOtherTone(&translation.content)
    stopSpeaking(unless: next, in: &translation.content)
    active = translation
    presenter.showPanel(translation.content)
  }

  /// 「わかりやすく」のタブで別の訳案を選んだら「翻訳」のタブに戻す（TRN-18）。
  /// 前の訳案から作ったわかりやすくの文を、選んでいる訳案のものとして出さない・コピーしない。押し直すとその訳案で送る
  private static func leavePlainIfOtherTone(_ content: inout TranslationPanelContent) {
    guard content.resultTab == .plain, content.plain?.tone != content.selectedTone else { return }
    content.resultTab = .translation
  }

  /// 訳案を選ぶ（クリック）
  func select(_ tone: TranslationTone) {
    guard var translation = active,
      translation.content.completedCandidates.contains(where: { $0.tone == tone })
    else { return }
    translation.content.selectedTone = tone
    Self.leavePlainIfOtherTone(&translation.content)
    stopSpeaking(unless: tone, in: &translation.content)
    active = translation
    presenter.showPanel(translation.content)
  }

  // MARK: - 読み上げ

  /// 訳案を読み上げる。その訳案を読み上げている途中なら止める（#443）。
  ///
  /// 読み上げる訳案を選ぶ（ほかの訳案の読み上げは止める）。届き終わっていない訳案・声のない言語では何もしない
  func toggleSpeech(_ tone: TranslationTone) {
    // 失敗画面・同じ言語の画面では訳案の行を出さないので読み上げない
    guard var translation = active, translation.content.canSpeak,
      translation.content.phase == .translating || translation.content.phase == .finished,
      let candidate = translation.content.completedCandidates.first(where: { $0.tone == tone })
    else { return }
    if translation.content.speakingTone == tone {
      stopSpeaking()
      translation.content.speakingTone = nil
    } else {
      stopSpeaking()
      let number = speechNumber
      translation.content.selectedTone = tone
      translation.content.speakingTone = tone
      speaker.speak(candidate.text, in: translation.content.target) { [weak self] in
        self?.didFinishSpeaking(number)
      }
    }
    active = translation
    presenter.showPanel(translation.content)
  }

  private func didFinishSpeaking(_ number: Int) {
    guard number == speechNumber, var translation = active,
      translation.content.speakingTone != nil
    else { return }
    translation.content.speakingTone = nil
    active = translation
    presenter.showPanel(translation.content)
  }

  /// 読み上げを止める。止めた後に届いた「読み終えた」は無視する
  private func stopSpeaking() {
    speechNumber += 1
    speaker.stop()
  }

  /// 別の訳案を選んだら読み上げを止める
  private func stopSpeaking(unless tone: TranslationTone, in content: inout TranslationPanelContent)
  {
    guard let speaking = content.speakingTone, speaking != tone else { return }
    stopSpeaking()
    content.speakingTone = nil
  }

  /// 選んでいる訳案をコピーする（⌘C）。コピーできたら `true`
  @discardableResult
  func copySelected() -> Bool {
    guard let content = active?.content else { return false }
    // 「わかりやすく」のタブでは、わかりやすくした文をコピーする（届き終わるまではコピーしない）
    if content.resultTab == .plain {
      guard let text = content.applicablePlainText else { return false }
      return presenter.copy(text)
    }
    guard let candidate = content.applicableCandidate else { return false }
    return presenter.copy(candidate.text)
  }

  /// 原文をコピーする。コピーできたら `true`
  @discardableResult
  func copySource() -> Bool {
    guard let source = active?.content.source else { return false }
    return presenter.copy(source)
  }

  // MARK: - 置き換え

  /// 選んでいる訳案で選択範囲を置き換える（Enter）。
  ///
  /// 置き換えた後に別の訳案で置き換えるときは、置き換えた範囲に前の訳案が残っているかを確かめる。
  /// 置き換えられなければ、訳案をコピーできるパネルへ退避してパネルを閉じる（例外6）。
  @discardableResult
  func replace() async -> TranslationReplaceResult {
    // 「わかりやすく」・URL 翻訳の訳はコピーだけ使い、選択範囲を置き換えない（TRN-18・19）
    guard !isWriting, let translation = active, translation.content.canReplace,
      !translation.content.isPage,
      translation.content.resultTab == .translation,
      let captured = translation.selection,
      let candidate = translation.content.applicableCandidate
    else { return .noCandidate }
    guard candidate.tone != translation.content.replacedTone else { return .noCandidate }
    isWriting = true
    defer { isWriting = false }
    // 読み戻しを待つ間に訳し直した・言い直しが届き終わったら、新しい訳案を置き換え済みにしない
    let candidates = candidateGeneration
    let previous = committed
    let base = previous?.currentSelection ?? captured

    let outcome = await selection.replace(
      in: base.target, app: base.app, range: base.range, expected: base.text,
      with: candidate.text)
    // 読み戻しを待つ間に閉じた・次の翻訳を始めたなら、元に戻せる範囲にも結果の表示にも使わない
    let stillOpen = active?.generation == translation.generation
    switch outcome {
    case .success(let replacement):
      if generation == translation.generation {
        committed =
          previous.map { ReplacedSelection($0, replacedWith: candidate.text) }
          ?? ReplacedSelection(
            captured, replacedWith: candidate.text,
            valueLengthBefore: replacement.valueLengthBefore)
      }
      presenter.showNotice(.replaced(verified: replacement.result == .verified(.accessibility)))
      if stillOpen, var current = active {
        if sender.preferences().closesAfterReplace {
          close()
        } else {
          // 戻し訳を始めても訳案は変わらないので、送信の番号ではなく訳案の世代で見分ける
          if candidateGeneration == candidates {
            current.content.replacedTone = candidate.tone
          }
          current.content.canUndo = committed != nil
          active = current
          presenter.showPanel(current.content)
        }
      }
      return .replaced(replacement.result)
    case .failure(let cause):
      if stillOpen { close() }
      presenter.showFallback(text: candidate.text, cause: cause)
      return .fallback(cause)
    }
  }

  // MARK: - 元に戻す

  /// 直前に置き換えた範囲を原文へ戻す。一度だけ行える。
  ///
  /// アプリの ⌘Z で戻せる入力欄では、すでに原文に戻っていれば何もしない。
  @discardableResult
  func undo() async -> TranslationUndoResult {
    guard !isWriting, let replaced = committed else { return .nothingToUndo }
    isWriting = true
    defer { isWriting = false }
    committed = nil
    let undoneGeneration = generation
    defer {
      // 戻した（戻さなかった）後もパネルが開いていれば、元に戻すを消す
      if generation == undoneGeneration, var current = active {
        current.content.replacedTone = nil
        current.content.canUndo = false
        active = current
        presenter.showPanel(current.content)
      }
    }

    switch selection.restorationCheck(of: replaced) {
    case .alreadyRestored:
      presenter.showNotice(.alreadyRestored)
      return .alreadyRestored
    case .changed:
      presenter.showFallback(text: replaced.originalText, cause: .changedSinceCommit)
      return .fallback(.changedSinceCommit)
    case .stillReplaced:
      break
    }
    switch await selection.restore(
      replaced, expected: replaced.replacementText, with: replaced.originalText)
    {
    case .success(let replacement):
      presenter.showNotice(.restored(verified: replacement.result == .verified(.accessibility)))
      return .restored(replacement.result)
    case .failure(let cause):
      presenter.showFallback(text: replaced.originalText, cause: cause)
      return .fallback(cause)
    }
  }

  // MARK: - 閉じる

  /// ウィンドウを閉じる（Esc）。送信中なら止める。元に戻せる置き換えは残す
  func close() {
    // 続きの質問の回答の途中なら、届いた分を残して履歴に保存してから閉じる
    settleFollowUp(showsPanel: false)
    stopTranslation()
    stopSpeaking()
    guard isWindowOpen else { return }
    undoableDeletion?.expiry.cancel()
    undoableDeletion = nil
    isWindowOpen = false
    active = nil
    historyLoad?.cancel()
    usageLoad?.cancel()
    historyEntries = []
    historyEntriesGeneration = nil
    pendingHistoryOpen = nil
    chosenEmptyTarget = nil
    shownHistoryEnabled = nil
    presenter.dismissPanel()
    onFinish?()
  }
}
