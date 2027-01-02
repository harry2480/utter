import AzooKeyKeyboard
import KeyboardViews
import Network
import SwiftUI
import UIKit
import UtterCore
import UtterPersistence

/// utter のカスタムキーボード（iOS-02〜09）。
///
/// OS の状態を UtterCore の `KeyboardEnvironment` に変換し、提示する操作と案内は `KeyboardAvailability` に、
/// 共有結果の選択・プレビュー・二重挿入の防止・消す操作は UtterPersistence の `SharedResultInsertionCoordinator` に、
/// 結果ごとに出す操作（挿入・入っていた・もう一度入れる・消す）と残り時間は `SharedResultKeyboardPanel` に任せる。
/// ここは画面と OS の値の受け渡しだけを持つ。
///
/// - 挿入を確認できなくても自動ではやり直さず、「入っていた」か「もう一度入れる」を利用者に選んでもらう（iOS-IPC-03）
/// - フルアクセスをオンにする手順は表示するだけで、設定アプリを開かない（iOS-03, iAC-07）
///
/// - マイク録音・STT モデル・クラウド認証トークン・ネットワーク送信を持たない（iAC-08）。録音は本体アプリで行う
/// - 挿入は `UITextDocumentProxy` だけで行い、利用者の明示的な挿入操作まで挿入しない（iOS-05, iAC-04）
/// - セキュア入力欄・電話番号欄・判定できない欄では共有結果を読まず、文字入力と地球儀キーだけを残す（iOS-09, iAC-06）
/// - 本体アプリを開くのは公開 API（SwiftUI の `OpenURLAction`。`HostAppOpener` に任せる）で、自アプリの
///   URL スキームを設定したときだけ。開けなければ手動で切り替える案内を出す（iOS-03, iAC-05）
/// - 入力した文字・本文をログに出さず、保持もしない
final class KeyboardViewController: UIInputViewController {
  /// 共有結果を読む準備の結果
  private enum SharedServices {
    /// App Group を設定していないビルド
    case notConfigured
    /// App Group のコンテナを取得できない
    case unavailable
    case ready(
      coordinator: SharedResultInsertionCoordinator, hostAppStatus: HostAppStatusStore,
      standby: KeyboardStandbyDictation?)
  }

  /// 共有結果の表示の状態
  private enum PreviewState: Equatable {
    case loading
    case loaded(SharedResultPreview)
    /// 結果を読めなかった（端末のロック中など）
    case failed
    /// 挿入した直後。次にキーボードを表示するまで別の結果を出さない
    case cleared
  }

  /// 共有コンテナから読んだ内容
  private struct SharedSnapshot {
    var container: SharedContainerState
    var sessionID: SessionID?
    var preview: PreviewState
    /// 結果の種類（Compose の下書き・指示だけ, iOS-11）。読めなかった・結果がないときは `nil`（直す操作を出さない）
    var kind: SharedResultKind?
    /// 話しながら入れた録音の残りか、入れ終えた分を除けなかった結果か（iOS-13）。先頭がすでに入っているかもしれない
    var mayRepeatStreamed = false
  }

  private let configuration = KeyboardConfiguration()
  /// 入力欄への挿入。最後に入れた本文を覚え、「取り消す」に使う
  private lazy var textInserter = TextDocumentProxyInserter(controller: self)
  /// 最後に入れた文章を消す（入れてから直す）
  private let undoInsertionButton = KeyboardViewController.makeActionButton(
    title: "取り消す", style: .outline)
  private lazy var services = makeServices()
  /// 本体アプリのセットアップ画面への報告の書き込み先。App Group を設定したビルドだけ（#200）
  private lazy var setupReportStore = configuration.appGroupID.flatMap {
    KeyboardSetupReportStore(groupIdentifier: $0)
  }
  /// 本体アプリで変えた文字の面の設定（iOS-IME-07, #283）。読むだけ。App Group を設定したビルドだけ
  private lazy var inputSettingsStore = configuration.appGroupID.flatMap {
    KeyboardInputSettingsStore(groupIdentifier: $0)
  }
  /// 本体アプリで作ったカスタムタブと着せ替え（iOS-IME-06, #284）。読むだけ。App Group を設定したビルドだけ
  private lazy var customizationStore = configuration.appGroupID.flatMap {
    KeyboardCustomizationStore(groupIdentifier: $0)
  }
  /// 本体アプリの辞書の、読みのある語（iOS-IME-05, #285）。読むだけ。App Group を設定したビルドだけ
  private lazy var userDictionaryStore = configuration.appGroupID.flatMap {
    KeyboardUserDictionaryStore(groupIdentifier: $0)
  }
  /// キーボードに出す最近の履歴（iOS-HIST-04）。読むだけで、書き換え・削除しない。App Group を設定したビルドだけ
  private lazy var recentHistoryStore = configuration.appGroupID.flatMap {
    KeyboardRecentHistoryStore(groupIdentifier: $0)
  }
  /// 履歴を1回だけ入れる（連打で二重に入れない）
  private lazy var recentHistoryPicker = KeyboardRecentHistoryPicker(inserter: textInserter)
  /// 最後に読んだ最近の履歴。制限のある入力欄・フルアクセスがないときは読まない。閉じたら手放す
  private var recentHistory: KeyboardRecentHistory?
  /// 古い履歴の読み込みの結果で上書きしないための番号（共有結果の読み込みとは別に数える）
  private var recentHistoryGeneration = 0
  /// 履歴の一覧を出しているか
  private var showsRecentHistory = false
  /// 履歴の入口（音声入力の面の下の行、地球儀の右）
  private let recentHistoryButton = KeyboardViewController.makeRoundButton(
    symbol: "clock.arrow.circlepath", accessibilityLabel: "最近の履歴", filled: false)
  /// 履歴の一覧
  private let recentHistorySection = UIStackView()
  /// 最後に描いた一覧（出している件と押せるか）。変わったときだけボタンを作り直す（押している途中のボタンを消さない）
  private var renderedRecentHistory: (ids: [SessionID], enabled: Bool)?
  /// 待機の開始の要求の書き込み先（#267）と、録音中の音量の読み込み元。App Group を設定したビルドだけ
  private lazy var standbyStartStore = configuration.appGroupID.flatMap {
    StandbySessionStore(groupIdentifier: $0)
  }

  /// 文字の面（azooKey の画面とかな漢字変換, iOS-IME-01〜03）
  private lazy var textPane = AzooKeyTextPane()
  /// 最後の描画で、音声入力の面にマイクの行を出したか（文字の面のマイクを押したときに録音を始めてよいか）
  private var offersMicRow = false
  private let noticesLabel = KeyboardViewController.makeLabel()
  private let previewMessageLabel = KeyboardViewController.makeLabel()
  private let previewTextLabel = KeyboardViewController.makeLabel()
  private let statusLabel = KeyboardViewController.makeLabel()
  private let hostAppLabel = KeyboardViewController.makeLabel()
  private let remainingLabel = KeyboardViewController.makeLabel()
  private let fullAccessStepsLabel = KeyboardViewController.makeLabel()
  /// 挿入前の結果を声で直す（iOS-04）。話した内容を直し方の指示として本体アプリへ送る
  /// 挿入前の結果を本体アプリで手で直す（iOS-05）。キーボードの中では日本語入力を使えないため、本体アプリで直す
  private let editButton = KeyboardViewController.makeActionButton(
    title: "アプリで直す", style: .outline)
  /// 結果を入れてから、次のキーボード（標準の日本語キーボードなど）に切り替えて入力欄でそのまま直す（iOS-05）
  private let insertAndEditButton = KeyboardViewController.makeActionButton(
    title: "入れて直す", style: .outline)
  /// 更新の行（待機セッションを使わない従来の経路だけ）
  private let secondaryButtons = UIStackView()
  /// 声で直す・入れて直す・アプリで直すの行
  private let fixButtons = UIStackView()
  private let reviseButton = KeyboardViewController.makeActionButton(
    title: "声で直す", style: .outline)
  private let insertButton = KeyboardViewController.makeActionButton(
    title: "カーソルの位置に入れる", style: .accent)
  private let confirmInsertedButton = KeyboardViewController.makeActionButton(
    title: "入っていた", style: .accent)
  private let reinsertButton = KeyboardViewController.makeActionButton(
    title: "もう一度入れる", style: .outline)
  private let discardButton = KeyboardViewController.makeActionButton(title: "消す", style: .outline)
  private let reloadButton = KeyboardViewController.makeActionButton(title: "更新", style: .outline)
  private let fullAccessStepsButton = KeyboardViewController.makeActionButton(
    title: KeyboardMessages.showFullAccessSteps, style: .outline)
  /// 本体アプリを開く。上の行の切替の左に置く（iOS-03, iAC-05）
  private let openHostAppButton = KeyboardViewController.makeRoundButton(
    symbol: "arrow.up.forward.app", accessibilityLabel: "utter を開く")
  /// 文字の面の入力方式（フリック・ローマ字）のスイッチ。文字の面のときだけ、上の行の切替の左に出す（iOS-IME-01）。
  /// 配列の形のアイコンを2つ並べ、今の方式の側を塗る
  private let inputStyleSwitch = UIStackView()
  private let flickStyleButton = KeyboardViewController.makeInputStyleSegment(
    symbol: "circle.grid.3x3.fill", style: .flick)
  private let romanStyleButton = KeyboardViewController.makeInputStyleSegment(
    symbol: "keyboard", style: .roman)
  /// 文字の面のマイク。文字の面のときだけ、入力方式の切り替えの右に出す。音声入力の面のマイクと同じ操作をする（iOS-IME-01）
  private let keysMicButton = KeyboardViewController.makeRoundButton(
    symbol: "mic.fill", accessibilityLabel: "話す")
  private let primaryButtons = UIStackView()
  /// 「消す」と並ぶときの「カーソルの位置に入れる」の幅。長い名前を1行に収める
  private lazy var insertWidthRatio: NSLayoutConstraint = {
    let ratio = insertButton.widthAnchor.constraint(
      equalTo: discardButton.widthAnchor, multiplier: 1.6 / 0.7)
    // 出すボタンを切り替える途中で、隠れたボタンの幅 0 とぶつけない
    ratio.priority = UILayoutPriority(999)
    return ratio
  }()
  private let sharedResultSection = UIStackView()
  private let fullAccessSection = UIStackView()
  private let hostAppSection = UIStackView()

  private var snapshot = SharedSnapshot(container: .notConfigured, preview: .loading)
  /// 最後に読み込んだときの入力欄の制限。変わったら読み込み直す
  private var loadedRestrictions: Set<KeyboardFieldRestriction>?
  /// 読み込んだときの入力欄（`UITextDocumentProxy.documentIdentifier`）。別の入力欄に移ったら読み直す
  private var loadedDocumentIdentifier: UUID?
  /// 古い読み込みの結果で上書きしないための番号
  private var loadGeneration = 0
  /// キーボードを閉じた回数。閉じる前に始めた挿入を、表示し直した入力欄へ入れないための番号（iOS-06, #271）
  private var displayGeneration = 0
  /// 挿入・消す・挿入済みにする操作の途中。終わるまで次の操作を受けない
  private var isBusy = false
  private var statusMessage: String?
  private var hostAppOpenFailed = false
  /// 待機の開始の要求を書いて本体アプリを開いている途中（#267）。続けて押しても新しい要求を作らない
  /// （後の要求で前の要求を上書きすると、先に届いた URL が要求を消し、どちらの URL でも待機が始まらない）
  private var isOpeningHostAppToStartStandby = false
  private var showsFullAccessSteps = false

  /// 本体アプリを開く要求。開くのは `HostAppOpenerView`（SwiftUI の `OpenURLAction`）
  private let hostAppOpenRequest = HostAppOpenRequest()

  private var network = NetworkReachability.unknown
  private var networkMonitor: NWPathMonitor?
  private var networkTask: Task<Void, Never>?
  /// 表示している間、残り時間を更新する
  private var clockTask: Task<Void, Never>?
  /// 表示している間、待機セッションの状態を読み直す（iOS-04）。通知は読み直しのきっかけにだけ使う
  private var standbyTask: Task<Void, Never>?
  private var standbyObservation: StandbyDarwinObservation?
  private let micButton = KeyboardViewController.makeActionButton(title: "話す", style: .strong)
  private let micTitleLabel = KeyboardViewController.makeLabel()
  private let micSubtitleLabel = KeyboardViewController.makeLabel()
  private let micDotView = UIView()
  private let micCheckView = UIImageView(image: UIImage(systemName: "checkmark.circle"))
  private let micRow = UIStackView()
  private let micTextStack = UIStackView()
  private let bandCard = UIView()
  private let scrollView = UIScrollView()

  /// 音声入力の面とキーボードの面（設計: 上の切替か、横になぞって行き来する）
  private enum Pane { case voice, keys }
  private var pane = Pane.voice
  /// 録音中のカードを出している間は、面を音声入力に留める（カードを出すかどうかと同じ条件）
  private var paneLocked = false
  /// 閉じる途中か。閉じ始めてから閉じ終わるまでは、入力欄に何も入れない
  private var isClosing = false
  /// 最後に画面へ反映した面と固定。変わったときだけ描き直す
  private var appliedPane: (pane: Pane, locked: Bool)?
  /// 本体アプリを開くボタンを出せる入力欄・ビルドか（`render()` で決める）
  private var canOpenHostApp = false
  /// 上の行の幅が、文字の面のボタンを全部並べるのに足りないか（`viewWillLayoutSubviews()` で決める）
  private var isHeaderNarrow = false
  /// 上の行（左にキーボードを下げるボタン、右に面の小さな切替。録音中は切替の代わりに経過時間）
  private let headerRow = UIStackView()
  /// キーボードを下げる。どちらの面からでも使えるよう上の行の左端に置く。録音中・処理中は出さない（閉じると録音を捨てうる）
  private let dismissButton = KeyboardViewController.makeRoundButton(
    symbol: "keyboard.chevron.compact.down", accessibilityLabel: "キーボードを下げる", filled: false)
  private let paneTrack = UIView()
  private let paneVoiceButton = KeyboardViewController.makePaneButton(
    title: "音声入力", symbol: "waveform")
  private let paneKeysButton = KeyboardViewController.makePaneButton(
    title: "キーボード", symbol: "keyboard")
  /// 面を重ねる場所。表示している面だけを出す
  private let paneArea = UIView()
  private let voicePane = UIStackView()
  /// 音声入力の面の下の行（地球儀・改行。録音中・処理中は地球儀と注意書き）
  private let voiceKeysRow = UIStackView()
  private let voiceGlobeButton = KeyboardViewController.makeRoundButton(
    symbol: "globe", accessibilityLabel: "キーボードを切り替える", filled: false)
  /// Compose（iOS-11）。マイクのボタンの左に置く。押すと何を書くかを話す録音を始め、もう一度押すと止める
  private let voiceComposeButton = KeyboardViewController.makeRoundButton(
    symbol: "pencil", accessibilityLabel: "話して文章を作る")
  /// 1文字消す。マイクのボタンの右に置く
  private let voiceDeleteButton = KeyboardViewController.makeRoundButton(
    symbol: "delete.left", accessibilityLabel: "1文字消す")
  private let voiceNewlineButton = KeyboardViewController.makeRoundButton(
    symbol: "return", accessibilityLabel: "改行")
  /// マイクのボタン（中央）と 1文字消す（右端）を置く場所
  private let micButtonArea = UIView()

  // 録音中・認識中のカード（設計: 音声入力の面 録音中・認識・整形中）
  private let busyCard = UIView()
  /// カードの上の案内（開始しています・文字にしています）。録音中は波形を出すので隠す
  private let bandTitleLabel = KeyboardViewController.makeBandLabel(
    size: 14, color: UtterPalette.secondaryText)
  /// 録音中の経過時間。上の行の右に、面の切替の代わりに出す
  private let bandElapsedLabel = KeyboardViewController.makeBandLabel(
    size: 15, color: UtterPalette.secondaryText, monospaced: true)
  /// 下の行の注意書き（閉じると捨てる・閉じても残る）
  private let bandCaptionLabel = KeyboardViewController.makeBandLabel(
    size: 12, color: UtterPalette.secondaryText)
  private let bandCancelButton = KeyboardViewController.makeRoundButton(
    symbol: "xmark", accessibilityLabel: "やめる")
  private let bandStopButton = KeyboardViewController.makeActionButton(
    title: "止めて入れる", style: .pill)
  /// 止めるボタン（中央）とやめるボタン（左端）を置く場所
  private let bandButtonArea = UIView()
  /// 録音中の音量の波形。本体アプリが書いた音量を描く
  private let bandWaveformView = KeyboardWaveformView()
  /// 録音中の途中の文字。本体アプリが書いたものを波形の上に出す（表示だけで、保存・挿入には使わない）
  private let bandTranscriptLabel = KeyboardViewController.makeBandLabel(size: 15)
  /// 録音中、音量と途中の文字を細かく読み直す
  private var levelTask: Task<Void, Never>?
  /// 音量と途中の文字を読み直しているセッション
  private var levelSessionID: SessionID?
  /// 録音中の経過時間の起点。録音が始まったときにキーボード側で控える（本体アプリの時間とは別）
  private var recordingStartedAt: Date?

  /// 共有結果への操作と、そのボタン。並べる順は `SharedResultKeyboardPanel.actions` が決める
  private var actionButtons: [(SharedResultKeyboardAction, UIButton)] {
    [
      (.insert, insertButton), (.confirmInserted, confirmInsertedButton),
      (.reinsert, reinsertButton), (.discard, discardButton),
    ]
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    buildLayout()
    render()
    // 文字の大きさの設定が変わったら、切替のボタンの文字を描き直す
    registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
      (self: KeyboardViewController, _: UITraitCollection) in
      // 描き直すだけなので、入力先（キーボードの中の検索欄など）は変えない
      self.appliedPane = nil
      self.applyPane(animated: false, resetsInputTarget: false)
    }
    // ライト・ダークが変わったら、文字の面のテーマと入力方式のスイッチの枠の色を選び直す
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
      (self: KeyboardViewController, _: UITraitCollection) in
      self.textPane.updateTheme(for: self.traitCollection)
      self.inputStyleSwitch.layer.borderColor =
        UtterPalette.line.resolvedColor(with: self.traitCollection).cgColor
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    isClosing = false
    statusMessage = nil
    hostAppOpenFailed = false
    isOpeningHostAppToStartStandby = false
    showsFullAccessSteps = false
    showsRecentHistory = false
    // 表示のたびに、話せる入力欄なら音声入力の面から、制限のある入力欄ならキーボードの面から始める（iOS-09）
    pane = currentInputField().restrictions.isEmpty ? .voice : .keys
    // 本体アプリで変えた入力方式・ライブ変換・学習を、文字の面を出す前に写す（フルアクセスがなければ既定, iOS-IME-04・07）
    AzooKeyInputSettings.apply(store: inputSettingsStore, hasFullAccess: hasFullAccess)
    textPane.willAppear(
      controller: self, hasFullAccess: hasFullAccess,
      userWords: AzooKeyInputSettings.userWords(
        store: userDictionaryStore, hasFullAccess: hasFullAccess),
      customTheme: AzooKeyCustomization.apply(
        store: customizationStore, hasFullAccess: hasFullAccess))
    applyPane(animated: false)
    // 面が前回と同じでも、本体アプリの設定で入力方式が変わっていれば、切り替えのボタンの表示を直す
    renderInputStyleButton()
    startNetworkMonitor()
    startClock()
    startStandbyLoop()
    reload()
    reportSetup()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // 標準辞書はキーボードを表示した後に読み込む（iOS-PERF-01）
    textPane.didAppear(textDocumentProxy)
    insertEditedResultIfRequested()
  }

  override func viewWillDisappear(_ animated: Bool) {
    // 話している途中の未確定の文字は、文字の面が確定させる前に消し、閉じ終わるまでに出し直さない（iOS-13）
    isClosing = true
    textInserter.discardProvisional()
    // 入力中の文字を確定し、変換の状態を片付ける
    textPane.willDisappear()
    super.viewWillDisappear(animated)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // 閉じたことを、待たずに記録する。閉じる前に始めた挿入を、表示し直した入力欄へ入れない（iOS-06, #271）
    displayGeneration += 1
    textInserter.forgetLastInsertion()
    standby?.invalidatePendingInsertion()
    // 閉じている間は履歴の本文を持たない（一覧のボタンの題と操作も本文を持つため、ボタンごと外す）
    recentHistory = nil
    recentHistoryGeneration += 1
    showsRecentHistory = false
    for view in recentHistorySection.arrangedSubviews {
      recentHistorySection.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    renderedRecentHistory = nil
    stopNetworkMonitor()
    stopClock()
    stopStandbyLoop()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    voiceGlobeButton.isHidden = !needsInputModeSwitchKey
    let width = (inputView ?? view).bounds.width
    let narrow =
      width > 0
      && width - Self.headerLeadingInset - Self.headerTrailingInset < Self.keysHeaderContentWidth
    if narrow != isHeaderNarrow {
      isHeaderNarrow = narrow
      renderHeaderButtons()
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // 文字の面の領域が決まってから、azooKey の画面をその大きさに収める
    textPane.layout(in: paneArea.bounds.size)
  }

  override func textWillChange(_ textInput: (any UITextInput)?) {
    super.textWillChange(textInput)
    textPane.textWillChange(textDocumentProxy)
  }

  /// 選ぶ範囲が変わったとき。候補バーのコピーを押せるかを直す
  override func selectionDidChange(_ textInput: (any UITextInput)?) {
    super.selectionDidChange(textInput)
    textInserter.fieldDidChange()
    textPane.useInputField(textDocumentProxy)
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    textInserter.fieldDidChange()
    // 変換の状態を入力欄に合わせる（文脈は変換に使うだけで、保存・記録しない, iOS-IME-02）
    textPane.textDidChange(textDocumentProxy)
    // 入力欄を移ったとき（制限が変わったとき・別の入力欄になったとき）は、共有結果と履歴を読み直す。
    // 同じ入力欄の文字の変更では読み直さない
    if currentInputField().restrictions != loadedRestrictions
      || textDocumentProxy.currentDocumentIdentifier != loadedDocumentIdentifier
    {
      reload()
    }
  }

  // MARK: 状態

  private func makeServices() -> SharedServices {
    guard let appGroupID = configuration.appGroupID else {
      return .notConfigured
    }
    guard let store = SharedResultStore(groupIdentifier: appGroupID),
      let hostAppStatus = HostAppStatusStore(groupIdentifier: appGroupID)
    else {
      return .unavailable
    }
    // 入れた結果のセッションIDの控えを書く（本体アプリが「閉じても録音を続ける」の結果を履歴に残すため, iOS-HIST-02）。
    // 控えはセッションIDだけで、本文は書かない
    let coordinator = SharedResultInsertionCoordinator(
      store: store, inserter: textInserter,
      receipts: SharedResultInsertionReceiptStore(groupIdentifier: appGroupID))
    // 待機セッションの置き場所を開けなければ、従来の経路（本体アプリで録音）だけにする
    let standby = StandbySessionStore(groupIdentifier: appGroupID).map { standbyStore in
      let dictation = KeyboardStandbyDictation(
        signals: NotifyingKeyboardStandbySignals(store: standbyStore, groupIdentifier: appGroupID),
        inserter: coordinator, streamingField: textInserter, streamProgress: standbyStore,
        canInsert: { [weak self] in
          guard let self else { return false }
          return !isClosing && viewIfLoaded?.window != nil
        })
      dictation.onChange = { [weak self] in self?.standbyStateChanged() }
      return dictation
    }
    return .ready(coordinator: coordinator, hostAppStatus: hostAppStatus, standby: standby)
  }

  private func currentInputField() -> KeyboardInputField {
    KeyboardInputField(textDocumentProxy)
  }

  private func currentAvailability() -> KeyboardAvailability {
    // フルアクセスがないとキーボードはネットワークを使えず、オフラインと区別できないため観測しない
    let environment = KeyboardEnvironment(
      hasFullAccess: hasFullAccess, sharedContainer: snapshot.container,
      inputField: currentInputField(), network: hasFullAccess ? network : .unknown)
    return KeyboardAvailability(environment, at: Date())
  }

  /// 共有結果を読み直す。制限のある入力欄では読まない（`KeyboardAvailability` の契約）
  private func reload() {
    loadGeneration += 1
    let generation = loadGeneration
    let restrictions = currentInputField().restrictions
    loadedRestrictions = restrictions
    loadedDocumentIdentifier = textDocumentProxy.currentDocumentIdentifier
    reloadRecentHistory(restrictions: restrictions)
    guard restrictions.isEmpty else {
      // 制限のある入力欄では `KeyboardAvailability` が共有コンテナの状態を使わない
      snapshot = SharedSnapshot(container: .unavailable, preview: .cleared)
      // 話せない入力欄へ移ったら、文字を打てるキーボードの面にする（iOS-09）
      pane = .keys
      render()
      return
    }
    switch services {
    case .notConfigured:
      snapshot = SharedSnapshot(container: .notConfigured, preview: .cleared)
      render()
    case .unavailable:
      snapshot = SharedSnapshot(container: .unavailable, preview: .cleared)
      render()
    case .ready(let coordinator, let hostAppStatus, let standby):
      if case .available = snapshot.container {
        snapshot.preview = .loading
      } else {
        snapshot = SharedSnapshot(container: .available(hostApp: nil), preview: .loading)
      }
      render()
      let hasFullAccess = hasFullAccess
      Task {
        let loaded = await Self.load(
          coordinator: coordinator, hostAppStatus: hostAppStatus, standby: standby,
          hasFullAccess: hasFullAccess)
        guard generation == loadGeneration else { return }
        snapshot = loaded
        render()
      }
    }
  }

  /// 最近の履歴を読み直す。制限のある入力欄・フルアクセスがないときは読まない（入口を出さない）
  private func reloadRecentHistory(restrictions: Set<KeyboardFieldRestriction>) {
    // 前に読んだ一覧（本体アプリで消した件を含みうる）を、読み直す間も出さない
    recentHistory = nil
    recentHistoryGeneration += 1
    let generation = recentHistoryGeneration
    guard restrictions.isEmpty, hasFullAccess, let store = recentHistoryStore else {
      showsRecentHistory = false
      return
    }
    Task {
      // 読めない・壊れているときは入口を出さない
      let loaded = try? await store.load()
      guard generation == recentHistoryGeneration else { return }
      recentHistory = loaded
      render()
    }
  }

  /// 表示している時点で、履歴の入口を出すか
  private func offersRecentHistory() -> Bool {
    KeyboardRecentHistoryPicker.showsEntry(
      history: recentHistory, hasFullAccess: hasFullAccess,
      restrictions: currentInputField().restrictions, at: Date())
  }

  /// 履歴の一覧を描き直す。本文は画面に出すだけで、ログ・保存には出さない
  private func renderRecentHistory() {
    let entries =
      showsRecentHistory
      ? KeyboardRecentHistoryPicker.entries(
        history: recentHistory, hasFullAccess: hasFullAccess,
        restrictions: currentInputField().restrictions, at: Date()) : []
    let enabled = !isBusy && !recentHistoryPicker.isInserting
    let current = showsRecentHistory ? (ids: entries.map(\.sessionID), enabled: enabled) : nil
    guard
      current?.ids != renderedRecentHistory?.ids
        || current?.enabled != renderedRecentHistory?.enabled
        || (current == nil) != (renderedRecentHistory == nil)
    else { return }
    renderedRecentHistory = current
    for view in recentHistorySection.arrangedSubviews {
      recentHistorySection.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    guard showsRecentHistory else { return }
    let title = Self.makeLabel()
    title.font = .systemFont(ofSize: 13)
    title.textColor = UtterPalette.secondaryText
    title.text = KeyboardMessages.recentHistoryTitle
    recentHistorySection.addArrangedSubview(title)
    for entry in entries {
      let button = Self.makeActionButton(title: entry.text, style: .outline)
      button.configuration?.titleLineBreakMode = .byTruncatingTail
      button.titleLabel?.numberOfLines = 2
      button.contentHorizontalAlignment = .leading
      button.isEnabled = enabled
      button.addAction(
        UIAction { [weak self] _ in self?.insertRecentHistory(entry) }, for: .touchUpInside)
      recentHistorySection.addArrangedSubview(button)
    }
    let close = Self.makeActionButton(title: "閉じる", style: .outline)
    close.addAction(
      UIAction { [weak self] _ in
        self?.showsRecentHistory = false
        self?.render()
      }, for: .touchUpInside)
    recentHistorySection.addArrangedSubview(close)
  }

  /// 選んだ履歴を1回だけ入れる。入ったか確かめられなくても、自動ではやり直さない（iOS-IPC-03）
  private func insertRecentHistory(_ entry: KeyboardRecentHistory.Entry) {
    // 入れる直前に、その時点の入力欄で判定し直す（制限のある入力欄には入れない, iOS-09）
    guard !isBusy, currentInputField().restrictions.isEmpty else {
      render()
      return
    }
    // タップを受けた処理の中で受け付けの印を立てる（続けて押されても二重に入れない）
    if let refused = recentHistoryPicker.accept(entry, at: Date()) {
      if let message = KeyboardMessages.recentHistoryOutcome(refused) { statusMessage = message }
      render()
      return
    }
    // 入れている間は一覧のボタンを押せなくする
    render()
    let display = displayGeneration
    // 選んだときの入力欄。入れる直前に別の入力欄へ移っていたら入れない（確かめられないものとして扱い、やり直さない）。
    // 入力欄の ID が取れないときも、同じ入力欄だと確かめられないため入れない
    let document = textDocumentProxy.currentDocumentIdentifier
    Task {
      let outcome = await recentHistoryPicker.insert(entry) {
        self.displayGeneration == display
          && document != nil
          && self.textDocumentProxy.currentDocumentIdentifier == document
          && self.currentInputField().restrictions.isEmpty
      }
      guard displayGeneration == display else { return }
      if let message = KeyboardMessages.recentHistoryOutcome(outcome) {
        statusMessage = message
        showsRecentHistory = false
      }
      render()
    }
  }

  private static func load(
    coordinator: SharedResultInsertionCoordinator, hostAppStatus: HostAppStatusStore,
    standby: KeyboardStandbyDictation?, hasFullAccess: Bool
  ) async -> SharedSnapshot {
    let sessionID: SessionID?
    do {
      sessionID = try await coordinator.latestSessionID()
    } catch {
      // 共有コンテナの一覧を読めない（フルアクセスなし・署名の不備）
      return SharedSnapshot(container: .unavailable, preview: .cleared)
    }
    // フルアクセスがないと、共有コンテナが権限エラーではなく空に見える場合がある（Phase i0 #56 で確認）。
    // 「結果なし」と区別できないため、結果が見つからなければ読めないものとして扱い、フルアクセスを案内する
    if sessionID == nil, !hasFullAccess {
      return SharedSnapshot(container: .unavailable, preview: .cleared)
    }
    // 本体アプリの状態は読めなければ使わない（案内を出さないだけで、共有結果の表示は続ける）
    let host = try? await hostAppStatus.load()
    let preview: PreviewState
    var kind: SharedResultKind?
    var mayRepeatStreamed = false
    if let sessionID {
      // 話しながら入れ終えた分は、出す前に結果から除く（iOS-13）。録音・処理の途中は、止めた後の処理に任せる
      var isUnsettled = false
      if let standby, !standby.isBusy {
        isUnsettled = await standby.settleStreamedResult(sessionID) == .unavailable
      }
      // プレビューと種類は同じ1回の読み込みから得る（間に置き換わっても食い違わない）
      if let loaded = try? await coordinator.previewWithKind(sessionID: sessionID) {
        preview = .loaded(loaded.preview)
        kind = loaded.kind
        if case .insertable = loaded.preview {
          mayRepeatStreamed = isUnsettled || loaded.isStreamSettled
        }
      } else {
        preview = .failed
      }
    } else {
      preview = .loaded(.notFound)
    }
    return SharedSnapshot(
      container: .available(hostApp: host), sessionID: sessionID, preview: preview, kind: kind,
      mayRepeatStreamed: mayRepeatStreamed)
  }

  /// キーボードが表示されたこととフルアクセスの有無を、本体アプリのセットアップ画面に伝える（#200）。
  /// 書くのは観測時刻とフルアクセスの有無だけで、入力した文字・本文は書かない。
  /// フルアクセスがないと書けない場合があり、そのときは本体アプリで手動で済んだことにしてもらう
  private func reportSetup() {
    guard let store = setupReportStore else { return }
    let report = KeyboardSetupReport(observedAt: Date(), hasFullAccess: hasFullAccess)
    Task {
      try? await store.save(report)
    }
  }

  // MARK: 操作

  /// 表示している共有結果に対して出す操作と残り時間。表示する時刻で決める
  private func currentPanel() -> SharedResultKeyboardPanel? {
    guard case .loaded(let preview) = snapshot.preview else {
      return nil
    }
    return SharedResultKeyboardPanel(preview, at: Date())
  }

  /// 利用者が選んだ共有結果への操作を行う。挿入結果が不明でも、自動ではやり直さない（iOS-IPC-03）
  /// - Parameter switchesKeyboardAfterInsert: 挿入できたら次のキーボード（標準の日本語キーボードなど）に切り替える（入れて直す）
  private func perform(
    _ action: SharedResultKeyboardAction, switchesKeyboardAfterInsert: Bool = false
  ) {
    guard !isBusy, case .ready(let coordinator, _, _) = services,
      let sessionID = snapshot.sessionID
    else {
      return
    }
    // 表示し直す前に期限を過ぎるなどして操作を出さなくなっていれば、何もせず表示を最新にする
    guard currentPanel()?.actions.contains(action) == true else {
      render()
      return
    }
    // 操作の直前に、その時点の入力欄で判定し直す（`KeyboardAvailability` の契約）
    guard currentAvailability().actions.contains(.sharedResult) else {
      statusMessage = KeyboardMessages.restrictedAtInsertion
      reload()
      return
    }
    isBusy = true
    render()
    let generation = loadGeneration
    let display = displayGeneration
    Task {
      let (message, finished) = await Self.run(
        action, sessionID: sessionID, coordinator: coordinator
      ) { self.displayGeneration == display }
      isBusy = false
      // 使い終えた結果は、読み直しの有無に関係なく待機側でも扱い終えたことにする（別の録音の結果は残す）
      if finished { standby?.resultHandled(sessionID: sessionID) }
      // 操作の間に読み直した（「更新」・キーボードの再表示・入力欄の移動）なら、古い操作の結果で表示を上書きしない
      guard generation == loadGeneration, snapshot.sessionID == sessionID else {
        reload()
        return
      }
      statusMessage = message
      if finished {
        // 挿入した・消した結果は削除済み。続けて別の結果を出さず、次にキーボードを表示したときに読み直す
        loadGeneration += 1
        snapshot.sessionID = nil
        snapshot.preview = .cleared
        snapshot.kind = nil
        render()
        // 入れて直す: 入れた文章をその場で直せるよう、次のキーボードに切り替える
        if switchesKeyboardAfterInsert, action == .insert {
          advanceToNextInputMode()
        }
      } else {
        reload()
      }
    }
  }

  /// 本体アプリで直して保存した結果があれば、表示されたこの入力欄に自動で入れる（アプリで直す → 戻る, iOS-05）。
  ///
  /// 要求は本体アプリが保存したときに書き、ここで1回だけ消費する（書いてから2分以内だけ有効）。
  /// 入れてよい入力欄（制限がない）で、表示が続いているときだけ入れる。入れられなければ確かめる画面に出す
  private func insertEditedResultIfRequested() {
    guard let store = standbyStartStore, case .ready(let coordinator, _, _) = services else {
      return
    }
    let display = displayGeneration
    Task {
      guard let sessionID = await store.consumeEditedInsertRequest(at: Date()) else { return }
      // Compose の下書き・指示だけの結果は、直した後も自動では入れず、確かめる画面に出す（iOS-11）
      guard (try? await coordinator.previewWithKind(sessionID: sessionID))?.kind == .refined else {
        reload()
        return
      }
      // 閉じた・入れてはいけない入力欄なら入れず、確かめる画面に出す
      // 要求を受け取るまでの間に録音を始めていた（開始の合図を書いている間を含む）ら、録音中に入れず確かめる画面に出す
      guard displayGeneration == display, !isBusy, standby?.isBusy != true,
        standby?.isStartingRecording != true,
        currentAvailability().actions.contains(.sharedResult)
      else {
        reload()
        return
      }
      isBusy = true
      // 読み込み途中の古い結果で表示を上書きしない
      loadGeneration += 1
      let generation = loadGeneration
      render()
      let (message, finished) = await Self.run(
        .insert, sessionID: sessionID, coordinator: coordinator
      ) { self.displayGeneration == display }
      isBusy = false
      // 入れた結果は、読み直しの有無に関係なく待機側でも扱い終えたことにする（別の録音の結果は残す）
      if finished { standby?.resultHandled(sessionID: sessionID) }
      // 挿入の間に読み直した（キーボードの再表示など）なら、古い完了で表示を上書きしない
      guard generation == loadGeneration else {
        reload()
        return
      }
      statusMessage = message
      if finished {
        // 入れた直後は「取り消す」で消せる
        snapshot.sessionID = nil
        snapshot.preview = .cleared
        snapshot.kind = nil
        render()
      } else {
        reload()
      }
    }
  }

  /// 共有結果への操作を行い、表示する文言と、結果を使い終えたか（挿入済み・消した）を返す
  private static func run(
    _ action: SharedResultKeyboardAction, sessionID: SessionID,
    coordinator: SharedResultInsertionCoordinator,
    isStillTarget: @escaping SharedResultInsertionTargetCheck
  ) async -> (message: String, finished: Bool) {
    switch action {
    case .insert, .reinsert:
      let outcome = try? await coordinator.insert(
        sessionID: sessionID, confirmedReinsertion: action == .reinsert,
        isStillTarget: isStillTarget)
      return (KeyboardMessages.outcome(outcome), outcome == .inserted)
    case .confirmInserted:
      let outcome = try? await coordinator.confirmInserted(sessionID: sessionID)
      return (KeyboardMessages.dismissal(outcome, action: action), outcome == .dismissed)
    case .discard:
      let outcome = try? await coordinator.discard(sessionID: sessionID)
      return (KeyboardMessages.dismissal(outcome, action: action), outcome == .dismissed)
    }
  }

  /// 本体アプリを開いて待機を始めてもらう（マイクの操作, iOS-03・iOS-04, #267）。
  ///
  /// URL は他のアプリからも開けるため、先に App Group へ開始の要求を書き、その ID を URL に添える。本体アプリは
  /// 同じ ID の要求を消費できたときだけ待機を始める。要求を書けなければ、本体アプリを開くだけにする
  /// 書いてから開き終えるまでは続けて押されても何もしない。開き終えた（開けなかったときを含む）か、
  /// キーボードを表示し直したら、次の要求を受け付ける
  private func openHostAppToStartStandby() {
    guard !isOpeningHostAppToStartStandby else { return }
    guard let scheme = configuration.hostAppURLScheme, let standbyStartStore else {
      openHostApp()
      return
    }
    isOpeningHostAppToStartStandby = true
    let request = StandbyStartRequest(at: Date())
    Task { [weak self] in
      let saved = (try? await standbyStartStore.saveStartRequest(request)) != nil
      let url = HostAppLaunchRequest.startStandbyURL(scheme: scheme, requestID: request.id)
      self?.openHostApp(saved ? url : nil) { [weak self] in
        self?.isOpeningHostAppToStartStandby = false
      }
    }
  }

  /// 本体アプリを開く。URL スキームを設定していない・開けなかったときは、手動で切り替える案内を出す（iOS-03, iAC-05）
  /// - Parameter completion: 開き終えた（開けなかったときを含む）ときに呼ぶ
  private func openHostApp(_ requestedURL: URL? = nil, completion: (() -> Void)? = nil) {
    guard let url = requestedURL ?? configuration.hostAppURL else {
      hostAppOpenFailed = true
      render()
      completion?()
      return
    }
    hostAppOpenRequest.open(url) { [weak self] accepted in
      completion?()
      guard let self else { return }
      hostAppOpenFailed = !accepted
      render()
    }
  }

  // MARK: 待機セッションの録音（iOS-03〜06）

  private var standby: KeyboardStandbyDictation? {
    guard case .ready(_, _, let standby) = services else { return nil }
    return standby
  }

  /// 待機セッションの状態を読み直し続ける。録音中は生存の印も書く。本体アプリからの通知でもすぐ読み直す
  private func startStandbyLoop() {
    guard standbyTask == nil, let standby else { return }
    if let appGroupID = configuration.appGroupID {
      standbyObservation = StandbyDarwinSignal.hostState.observe(groupIdentifier: appGroupID) {
        [weak self] in
        Task { @MainActor in
          guard let self, self.currentInputField().restrictions.isEmpty else { return }
          await self.standby?.tick()
        }
      }
    }
    standbyTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        // 制限のある入力欄では録音しない（iOS-09）
        if currentInputField().restrictions.isEmpty {
          await standby.tick()
        } else {
          await standby.keyboardClosed(reason: .restricted)
        }
        updateBandElapsed()
        // 録音の途中は細かく、そうでなければ間を空けて読み直す
        try? await Task.sleep(for: standby.isBusy ? .milliseconds(300) : .seconds(2))
      }
    }
  }

  /// キーボードが閉じられた。録音中なら取り消しを送る（iOS-06）
  private func stopStandbyLoop() {
    standbyTask?.cancel()
    standbyTask = nil
    standbyObservation = nil
    stopLevelLoop()
    guard let standby else { return }
    Task { await standby.keyboardClosed(reason: .dismissed) }
  }

  /// 録音中のセッションの音量と途中の文字を細かく読み直して出す。本体アプリが書かなくなったら（古い）波形は無音として描く
  private func startLevelLoop(_ sessionID: SessionID) {
    guard levelSessionID != sessionID else { return }
    stopLevelLoop()
    levelSessionID = sessionID
    guard let store = standbyStartStore else { return }
    levelTask = Task { [weak self] in
      while !Task.isCancelled {
        let live = try? await store.loadLiveCapture()
        guard !Task.isCancelled, let self else { return }
        let current = live.flatMap { $0.isCurrent(for: sessionID, at: Date()) ? $0 : nil }
        bandWaveformView.levels = current?.levels ?? []
        // 途中の文字は新しいものが届かなくなっても消さない（認識が止まっているだけのことがある）
        if let transcript = current?.transcript, !transcript.isEmpty {
          bandTranscriptLabel.text = transcript
          bandTranscriptLabel.isHidden = false
        }
        // 話しながら入れる録音なら、確定した部分のうちまだ入れていない分を入れ、変わりうる部分を未確定の文字で出す（iOS-13）
        if let text = current?.streamedText {
          await standby?.receiveStreamedText(
            text, provisional: current?.provisionalText ?? "", for: sessionID)
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  private func stopLevelLoop() {
    levelTask?.cancel()
    levelTask = nil
    levelSessionID = nil
    bandWaveformView.levels = []
    bandTranscriptLabel.text = nil
    bandTranscriptLabel.isHidden = true
  }

  private func standbyStateChanged() {
    if standby?.isBusy != true { textInserter.endStreaming() }
    if case .recording = standby?.state { textInserter.beginStreaming() }
    switch standby?.state {
    case .inserted:
      // 挿入した結果は削除済み。次にキーボードを表示するまで別の結果を出さない
      statusMessage = nil
      loadGeneration += 1
      snapshot.sessionID = nil
      snapshot.preview = .cleared
      snapshot.kind = nil
    case .resultReady, .insertionUnknown, .failed(.insertFailed):
      // 結果のプレビューと明示的な操作の画面に出す
      statusMessage =
        standby?.isStreamingStopped == true ? KeyboardMessages.streamingRemainder : nil
      reload()
    default:
      break
    }
    render()
  }

  /// 表示している挿入前の結果を声で直す録音を始める。止めるのはマイク（止めて直す）で行う
  private func tapRevise() {
    guard currentInputField().restrictions.isEmpty, let standby,
      let target = snapshot.sessionID
    else {
      render()
      return
    }
    statusMessage = nil
    textInserter.forgetLastInsertion()
    Task { await standby.revise(target) }
  }

  /// 表示している挿入前の結果を、本体アプリで手で直す。直して戻ると、直した結果を確かめる画面に出す
  private func tapEdit() {
    guard let target = snapshot.sessionID, let scheme = configuration.hostAppURLScheme,
      let url = HostAppLaunchRequest.editResultURL(scheme: scheme, sessionID: target)
    else {
      render()
      return
    }
    statusMessage = nil
    openHostApp(url)
  }

  /// 最後に入れた文章を消す（入れてから直す）。入力欄が変わっていれば消さずに知らせる
  private func undoLastInsertion() {
    statusMessage =
      textInserter.undoLastInsertion()
      ? KeyboardMessages.insertionUndone : KeyboardMessages.insertionNotUndone
    render()
  }

  /// 鉛筆ボタン（Compose, iOS-11）。待機していなければマイクと同じく本体アプリを開いて待機を始める。
  /// 本体アプリの状態で使えないと分かっていれば録音を始めず、理由と設定への案内を出す。録音中なら止める
  private func tapCompose() {
    guard let standby else { return }
    // 押した時点の入力欄で判定し直す（制限のある入力欄では録音しない, iOS-09）
    guard currentInputField().restrictions.isEmpty else {
      render()
      return
    }
    switch standby.state {
    case .unavailable:
      tapMic()
      return
    case .starting, .recording, .processing:
      // 録音中・処理中は鉛筆ボタンを出さない。止めるのは録音中のカードのボタン
      return
    default:
      break
    }
    if case .available(let host) = snapshot.container, let compose = host?.compose,
      let reason = KeyboardMessages.composeUnavailable(compose)
    {
      statusMessage = reason
      render()
      return
    }
    statusMessage = nil
    textInserter.forgetLastInsertion()
    Task {
      await standby.compose()
      render()
    }
  }

  /// 文字の面のマイク（上の行）。音声入力の面に移り、マイクの行を出せるときは録音を始める（iOS-IME-01）。
  /// 出せないとき（待機の状態を使えない・挿入前の結果がある）は、音声入力の面の案内・操作に任せる
  private func tapTextPaneMic() {
    guard !isBusy else { return }
    leaveTextPaneIfNeeded()
    switchPane(to: .voice)
    guard offersMicRow else { return }
    tapMic()
  }

  /// マイクのボタン。待機していれば録音を始め・止め、待機していなければ本体アプリを開く
  private func tapMic() {
    // 制限のある入力欄では録音しない（iOS-09）。押した時点でも確かめる
    guard currentInputField().restrictions.isEmpty else {
      render()
      return
    }
    guard let standby, standby.state != .unavailable else {
      // 待機していなければ、本体アプリを開いて待機を始めてもらう。利用者は元のアプリへ戻って、もう一度押す
      openHostAppToStartStandby()
      return
    }
    statusMessage = nil
    // 次の録音を始めたら、前に入れた文章は取り消せなくする（止める操作では忘れない）
    var isRecording = false
    if case .recording = standby.state { isRecording = true }
    if !isRecording {
      textInserter.forgetLastInsertion()
    }
    Task { await standby.toggle() }
  }

  // MARK: 残り時間

  /// 表示している間、残り時間と期限切れを画面に反映するため、定期的に表示し直す（読み込み直しはしない）
  private func startClock() {
    guard clockTask == nil else { return }
    clockTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(15))
        guard !Task.isCancelled, let self else { return }
        render()
      }
    }
  }

  private func stopClock() {
    clockTask?.cancel()
    clockTask = nil
  }

  // MARK: ネットワーク（案内のための観測だけ。送信はしない）

  private func startNetworkMonitor() {
    guard networkMonitor == nil else { return }
    let monitor = NWPathMonitor()
    let (stream, continuation) = AsyncStream.makeStream(
      of: NetworkReachability.self, bufferingPolicy: .bufferingNewest(1))
    monitor.pathUpdateHandler = { path in
      switch path.status {
      case .satisfied: continuation.yield(.online)
      case .unsatisfied: continuation.yield(.offline)
      default: continuation.yield(.unknown)
      }
    }
    monitor.start(queue: DispatchQueue(label: "utter.keyboard.network"))
    networkMonitor = monitor
    networkTask = Task { [weak self] in
      for await value in stream {
        guard let self else { return }
        if network != value {
          network = value
          render()
        }
      }
    }
  }

  private func stopNetworkMonitor() {
    networkMonitor?.cancel()
    networkMonitor = nil
    networkTask?.cancel()
    networkTask = nil
    network = .unknown
  }

  // MARK: 画面

  private func render() {
    guard isViewLoaded else { return }
    // 読み込んだときと入力欄の制限が変わっていれば（textDidChange が来ない場合も）、読み直してから表示する
    guard currentInputField().restrictions == loadedRestrictions else {
      reload()
      return
    }
    let availability = currentAvailability()

    let notices = availability.notices.map(KeyboardMessages.notice)
    noticesLabel.text = notices.joined(separator: "\n")
    noticesLabel.isHidden = notices.isEmpty

    // フルアクセスの手順は、利用者が「オンにする手順を見る」を押したときだけ出す（iAC-07）
    let offersFullAccessSteps = availability.actions.contains(.fullAccessSteps)
    fullAccessSection.isHidden = !offersFullAccessSteps
    fullAccessStepsButton.configuration?.title =
      showsFullAccessSteps
      ? KeyboardMessages.hideFullAccessSteps : KeyboardMessages.showFullAccessSteps
    fullAccessStepsLabel.text = KeyboardMessages.fullAccessSteps
    fullAccessStepsLabel.isHidden = !(offersFullAccessSteps && showsFullAccessSteps)

    let showsSharedResult = availability.actions.contains(.sharedResult)
    let panel = showsSharedResult ? currentPanel() : nil
    var previewText: String?
    var previewMessage: String?
    switch snapshot.preview {
    case .loading:
      previewMessage = KeyboardMessages.previewLoading
    case .loaded(let preview):
      previewMessage =
        panel?.isExpired == true
        ? KeyboardMessages.previewExpiredWhileShown : KeyboardMessages.preview(preview)
      switch preview {
      case .insertable(let text, _), .needsConfirmation(let text, _):
        previewText = text
      case .notFound, .notInsertable:
        break
      }
    case .failed:
      previewMessage = KeyboardMessages.previewLoadFailed
    case .cleared:
      break
    }
    // 待機セッションで挿入できる結果を出すときは、操作のボタンで足りるため案内の文を出さない（スクロールさせない）
    if standby != nil, case .loaded(.insertable) = snapshot.preview, panel?.isExpired != true {
      previewMessage = nil
    }
    // Compose の下書き・指示だけの結果は、種類を示してから入れてもらう（iOS-11）
    if case .loaded(.insertable) = snapshot.preview, panel?.isExpired != true {
      switch snapshot.kind {
      case .draft?: previewMessage = KeyboardMessages.composeDraftPreview
      case .instructionOnly?: previewMessage = KeyboardMessages.composeInstructionOnly
      case .refined?, nil: break
      }
    }
    previewMessageLabel.text = previewMessage
    previewMessageLabel.isHidden = previewMessage == nil
    Self.applyStyle(
      insertButton,
      title: snapshot.kind == .instructionOnly
        ? "指示をそのまま入れる" : "カーソルの位置に入れる",
      style: .accent, symbol: nil)
    let remaining = panel?.remainingMinutes.map(KeyboardMessages.remaining(minutes:))
    remainingLabel.text = remaining
    remainingLabel.isHidden = remaining == nil
    // 本文は画面に表示するだけ。ログ・保存には出さない
    previewTextLabel.text = showsSharedResult ? previewText : nil
    previewTextLabel.isHidden = !showsSharedResult || previewText == nil
    let actions = panel?.actions ?? []
    for (action, button) in actionButtons {
      button.isHidden = !actions.contains(action)
      button.isEnabled = !isBusy
    }
    let hasResultToHandle = actions.contains { $0 != .discard }
    primaryButtons.isHidden = !hasResultToHandle
    let pairsInsertWithDiscard = actions.contains(.insert) && actions.contains(.discard)
    primaryButtons.distribution = pairsInsertWithDiscard ? .fill : .fillEqually
    insertWidthRatio.isActive = pairsInsertWithDiscard
    // 直せるのは、挿入を待っている結果を出していて、録音していないときだけ
    // （録音中に本体アプリを開いたり、キーボードを切り替えたりすると、録音を捨てうる）
    var showsFix = false
    if case .loaded(.insertable) = snapshot.preview, actions.contains(.insert),
      standby?.isBusy != true, snapshot.kind == .refined
    {
      // 種類が分からない結果（読めなかった）は、下書きかもしれないため直す操作を出さない
      showsFix = true
    }
    // 声で直すのは、本体アプリが待機していて録音を始められるときだけ
    let showsRevise = showsFix && standby.map { $0.state != .unavailable } == true
    reviseButton.isHidden = !showsRevise
    reviseButton.isEnabled = !isBusy
    // 入れて直す・アプリで直すは録音を使わないため、待機していなくても出す。アプリで直すのは本体アプリを開けるビルドだけ
    editButton.isHidden = !showsFix || configuration.hostAppURLScheme == nil
    editButton.isEnabled = !isBusy
    insertAndEditButton.isHidden = !showsFix
    insertAndEditButton.isEnabled = !isBusy
    fixButtons.isHidden =
      reviseButton.isHidden && editButton.isHidden && insertAndEditButton.isHidden

    // マイクの行は、制限のない入力欄で、共有結果を読める（待機の状態を使える）ときだけ出す
    let standbyState = standby?.state ?? .unavailable
    let offersMic = showsSharedResult && standby != nil
    // マイクの行を出すときは、そこで待機を始めて録音から挿入まで済むため、従来の経路（共有結果の欄・本体アプリへ
    // 切り替える案内）は出さない。共有結果の欄は、挿入・確認する結果があるときだけ出す
    // 読み込みに失敗したときは、読み直せるよう失敗の案内と「更新」を出す
    let previewLoadFailed: Bool
    if case .failed = snapshot.preview {
      previewLoadFailed = true
    } else {
      previewLoadFailed = false
    }
    // 履歴の入口は、録音していない・結果の操作を出していないときだけ（iOS-HIST-04）。
    // 録音・処理のカードを出すかは、前回の描画の paneLocked ではなく今の状態で決める（終わった直後に入口を隠したままにしない）
    let showsBusyCard: Bool
    switch standbyState {
    case .starting, .recording, .processing: showsBusyCard = offersMic
    default: showsBusyCard = false
    }
    let offersHistory =
      offersRecentHistory() && !showsBusyCard && !hasResultToHandle && standby?.isBusy != true
    if !offersHistory { showsRecentHistory = false }
    recentHistoryButton.isHidden = !offersHistory
    recentHistoryButton.isEnabled = !isBusy
    recentHistorySection.isHidden = !showsRecentHistory
    renderRecentHistory()
    sharedResultSection.isHidden =
      showsRecentHistory || !showsSharedResult
      || (offersMic && !hasResultToHandle && !previewLoadFailed)
    // 待機していなくて、マイクから本体アプリを開けない（URL を設定していない・開けなかった）ときだけ、手動で切り替える案内を出す
    let needsManualGuide =
      standbyState == .unavailable && (configuration.hostAppURLScheme == nil || hostAppOpenFailed)
    // 挿入前の結果を出している間はマイクの行を隠し、結果の操作だけを出す（入れるか消すと戻る）
    offersMicRow = offersMic && !hasResultToHandle && !showsRecentHistory
    renderMicRow(standbyState, visible: offersMicRow)
    // 開く URL を設定したビルドで、本体アプリへの移動を出せる入力欄だけ出す（制限のある入力欄では出さない）
    canOpenHostApp =
      configuration.hostAppURL != nil && availability.actions.contains(.openHostApp)
    renderInputStyleButton()
    // 待機セッションでは状態を読み直し続けるため「更新」は要らない。読み込みに失敗したときは、案内どおり読み直せるよう出す
    reloadButton.isHidden = offersMic && !previewLoadFailed
    secondaryButtons.isHidden = reloadButton.isHidden
    renderBusyCard(standbyState, visible: offersMic)
    micButton.isEnabled = !isBusy
    voiceComposeButton.isEnabled = !isBusy
    let standbyMessage = KeyboardMessages.standbyStatus(
      standbyState, resumed: standby?.isResumedRecording ?? false)
    // 作り直されたキーボードでも知らせるため、結果を読んだときの印からも出す
    let remainder =
      hasResultToHandle && snapshot.mayRepeatStreamed ? KeyboardMessages.streamingRemainder : nil
    let message = [statusMessage ?? remainder, standbyMessage].compactMap { $0 }.joined(
      separator: "\n")
    statusLabel.text = message
    statusLabel.isHidden = message.isEmpty

    hostAppSection.isHidden =
      showsRecentHistory || !availability.actions.contains(.openHostApp)
      || (offersMic && !needsManualGuide)
    let guide =
      showsSharedResult
      ? KeyboardMessages.hostAppGuide : KeyboardMessages.hostAppGuideWithoutSharing
    hostAppLabel.text =
      hostAppOpenFailed ? guide + "\n" + KeyboardMessages.hostAppOpenFailed : guide
  }

  private func buildLayout() {
    let root: UIView = inputView ?? view
    addHostAppOpener(to: root)
    let height = root.heightAnchor.constraint(equalToConstant: 332)
    height.priority = .defaultHigh
    height.isActive = true

    for (action, button) in actionButtons {
      button.addAction(
        UIAction { [weak self] _ in self?.perform(action) }, for: .touchUpInside)
    }
    reloadButton.addAction(
      UIAction { [weak self] _ in
        self?.statusMessage = nil
        self?.reload()
      }, for: .touchUpInside)
    fullAccessStepsButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        showsFullAccessSteps.toggle()
        render()
      }, for: .touchUpInside)
    openHostAppButton.addAction(
      UIAction { [weak self] _ in self?.openHostApp() }, for: .touchUpInside)
    flickStyleButton.addAction(
      UIAction { [weak self] _ in self?.chooseInputStyle(.flick) }, for: .touchUpInside)
    romanStyleButton.addAction(
      UIAction { [weak self] _ in self?.chooseInputStyle(.roman) }, for: .touchUpInside)
    inputStyleSwitch.addArrangedSubview(flickStyleButton)
    inputStyleSwitch.addArrangedSubview(romanStyleButton)
    inputStyleSwitch.axis = .horizontal
    inputStyleSwitch.spacing = 2
    inputStyleSwitch.isLayoutMarginsRelativeArrangement = true
    inputStyleSwitch.directionalLayoutMargins = NSDirectionalEdgeInsets(
      top: 2, leading: 2, bottom: 2, trailing: 2)
    // 面の切り替え（塗った帯）と見分けるよう、細い枠だけにする
    inputStyleSwitch.layer.borderWidth = 1
    inputStyleSwitch.layer.borderColor =
      UtterPalette.line.resolvedColor(with: traitCollection).cgColor
    inputStyleSwitch.layer.cornerRadius = 18
    inputStyleSwitch.translatesAutoresizingMaskIntoConstraints = false
    inputStyleSwitch.heightAnchor.constraint(equalToConstant: 36).isActive = true
    keysMicButton.configuration?.baseForegroundColor = UtterPalette.accent
    keysMicButton.addAction(
      UIAction { [weak self] _ in self?.tapTextPaneMic() }, for: .touchUpInside)
    micButton.addAction(
      UIAction { [weak self] _ in self?.tapMic() }, for: .touchUpInside)

    previewTextLabel.font = .systemFont(ofSize: 15)
    previewTextLabel.textColor = UtterPalette.text
    previewTextLabel.numberOfLines = 3
    remainingLabel.textColor = UtterPalette.warningText
    remainingLabel.font = .systemFont(ofSize: 12)
    remainingLabel.textAlignment = .right
    noticesLabel.textColor = UtterPalette.warningText

    // 声で直す・手で直すの行、挿入・入っていた・もう一度入れるの行、消す・更新の行に分ける
    for button in [reviseButton, insertAndEditButton, editButton] {
      fixButtons.addArrangedSubview(button)
    }
    for button in [discardButton, insertButton, confirmInsertedButton, reinsertButton] {
      primaryButtons.addArrangedSubview(button)
    }
    // 3つ並ぶため、アイコンは付けない
    Self.applyStyle(reviseButton, title: "声で直す", style: .outline, symbol: nil)
    Self.applyStyle(insertAndEditButton, title: "入れて直す", style: .outline, symbol: nil)
    Self.applyStyle(editButton, title: "アプリで直す", style: .outline, symbol: nil)
    insertAndEditButton.addAction(
      UIAction { [weak self] _ in self?.perform(.insert, switchesKeyboardAfterInsert: true) },
      for: .touchUpInside)
    reviseButton.addAction(
      UIAction { [weak self] _ in self?.tapRevise() }, for: .touchUpInside)
    editButton.addAction(
      UIAction { [weak self] _ in self?.tapEdit() }, for: .touchUpInside)
    secondaryButtons.addArrangedSubview(reloadButton)
    for row in [fixButtons, primaryButtons, secondaryButtons] {
      row.axis = .horizontal
      row.spacing = 6
      row.distribution = .fillEqually
    }
    let sharedResultViews: [UIView] = [
      previewMessageLabel, remainingLabel, previewTextLabel, fixButtons, primaryButtons,
      secondaryButtons,
    ]
    let sections: [(UIStackView, [UIView])] = [
      (sharedResultSection, sharedResultViews),
      (fullAccessSection, [fullAccessStepsButton, fullAccessStepsLabel]),
      (hostAppSection, [hostAppLabel]),
    ]
    for (section, views) in sections {
      for view in views {
        section.addArrangedSubview(view)
      }
      section.axis = .vertical
      section.spacing = 4
    }

    // マイクの行: 状態の文字（点・題・補足）を中央に、その下にマイクのボタン（中央）と 1文字消す（右端）
    micDotView.translatesAutoresizingMaskIntoConstraints = false
    micDotView.layer.cornerRadius = 4.5
    micCheckView.translatesAutoresizingMaskIntoConstraints = false
    micCheckView.tintColor = UtterPalette.accent
    micCheckView.isHidden = true
    NSLayoutConstraint.activate([
      micDotView.widthAnchor.constraint(equalToConstant: 9),
      micDotView.heightAnchor.constraint(equalToConstant: 9),
      micCheckView.widthAnchor.constraint(equalToConstant: 24),
      micCheckView.heightAnchor.constraint(equalToConstant: 24),
    ])
    micTitleLabel.font = .systemFont(ofSize: 14)
    micTitleLabel.textColor = UtterPalette.secondaryText
    micSubtitleLabel.font = .systemFont(ofSize: 12)
    micSubtitleLabel.textAlignment = .center
    let titleRow = UIStackView(arrangedSubviews: [micDotView, micCheckView, micTitleLabel])
    titleRow.axis = .horizontal
    titleRow.alignment = .center
    titleRow.spacing = 6
    micTextStack.axis = .vertical
    micTextStack.alignment = .center
    micTextStack.spacing = 2
    micTextStack.addArrangedSubview(titleRow)
    micTextStack.addArrangedSubview(micSubtitleLabel)
    micTextStack.addArrangedSubview(undoInsertionButton)
    micTextStack.setCustomSpacing(8, after: micSubtitleLabel)
    undoInsertionButton.isHidden = true
    undoInsertionButton.addAction(
      UIAction { [weak self] _ in self?.undoLastInsertion() }, for: .touchUpInside)
    micButton.translatesAutoresizingMaskIntoConstraints = false
    micButtonArea.addSubview(micButton)
    micButtonArea.addSubview(voiceDeleteButton)
    voiceComposeButton.translatesAutoresizingMaskIntoConstraints = false
    micButtonArea.addSubview(voiceComposeButton)
    voiceComposeButton.addAction(
      UIAction { [weak self] _ in self?.tapCompose() }, for: .touchUpInside)
    NSLayoutConstraint.activate([
      micButton.centerXAnchor.constraint(equalTo: micButtonArea.centerXAnchor),
      micButton.topAnchor.constraint(equalTo: micButtonArea.topAnchor),
      micButton.bottomAnchor.constraint(equalTo: micButtonArea.bottomAnchor),
      micButton.heightAnchor.constraint(equalToConstant: 60),
      micButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 168),
      micButton.trailingAnchor.constraint(
        lessThanOrEqualTo: voiceDeleteButton.leadingAnchor, constant: -8),
      voiceDeleteButton.trailingAnchor.constraint(equalTo: micButtonArea.trailingAnchor),
      voiceDeleteButton.centerYAnchor.constraint(equalTo: micButtonArea.centerYAnchor),
      voiceDeleteButton.widthAnchor.constraint(equalToConstant: 46),
      voiceDeleteButton.heightAnchor.constraint(equalToConstant: 46),
      voiceComposeButton.leadingAnchor.constraint(equalTo: micButtonArea.leadingAnchor),
      voiceComposeButton.centerYAnchor.constraint(equalTo: micButtonArea.centerYAnchor),
      voiceComposeButton.widthAnchor.constraint(equalToConstant: 46),
      voiceComposeButton.heightAnchor.constraint(equalToConstant: 46),
      micButton.leadingAnchor.constraint(
        greaterThanOrEqualTo: voiceComposeButton.trailingAnchor, constant: 8),
    ])
    micRow.axis = .vertical
    micRow.alignment = .fill
    micRow.spacing = 12
    micRow.addArrangedSubview(micTextStack)
    micRow.addArrangedSubview(micButtonArea)

    recentHistorySection.axis = .vertical
    recentHistorySection.spacing = 4
    recentHistorySection.isHidden = true
    let panel = UIStackView(arrangedSubviews: [
      noticesLabel, fullAccessSection, micRow, statusLabel, recentHistorySection,
      sharedResultSection, hostAppSection,
    ])
    panel.axis = .vertical
    panel.spacing = 10
    panel.translatesAutoresizingMaskIntoConstraints = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(panel)

    bandCard.addSubview(scrollView)
    root.backgroundColor = UtterPalette.keyboardBackground

    buildBusyCard()
    buildVoiceKeysRow()
    voicePane.axis = .vertical
    voicePane.spacing = 10
    for view in [bandCard, busyCard, voiceKeysRow] {
      voicePane.addArrangedSubview(view)
    }
    bandCard.setContentHuggingPriority(.defaultLow, for: .vertical)
    busyCard.setContentHuggingPriority(.defaultLow, for: .vertical)
    voiceKeysRow.setContentHuggingPriority(.required, for: .vertical)

    buildHeader(in: root)
    paneArea.translatesAutoresizingMaskIntoConstraints = false
    paneArea.clipsToBounds = true
    root.addSubview(paneArea)
    voicePane.translatesAutoresizingMaskIntoConstraints = false
    paneArea.addSubview(voicePane)
    textPane.attach(to: self, in: paneArea)
    // 横になぞって面を切り替える（左へ: キーボードの面、右へ: 音声入力の面）
    for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
      let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handlePaneSwipe(_:)))
      swipe.direction = direction
      // 状態のカードのスクロールと同時に認識し、カードの上でも横になぞれば面を切り替える
      swipe.delegate = self
      paneArea.addGestureRecognizer(swipe)
    }

    // 状態のカードは録音中に隠す。高さ0とぶつからないよう、縦の制約は必須にしない
    let scrollTop = scrollView.topAnchor.constraint(equalTo: bandCard.topAnchor, constant: 12)
    let scrollBottom = scrollView.bottomAnchor.constraint(
      equalTo: bandCard.bottomAnchor, constant: -12)
    scrollTop.priority = .almostRequired
    scrollBottom.priority = .almostRequired
    NSLayoutConstraint.activate([
      paneArea.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
      paneArea.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
      paneArea.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 6),
      paneArea.bottomAnchor.constraint(
        equalTo: root.safeAreaLayoutGuide.bottomAnchor, constant: -10),
      voicePane.leadingAnchor.constraint(equalTo: paneArea.leadingAnchor, constant: 4),
      voicePane.trailingAnchor.constraint(equalTo: paneArea.trailingAnchor, constant: -4),
      voicePane.topAnchor.constraint(equalTo: paneArea.topAnchor),
      voicePane.bottomAnchor.constraint(equalTo: paneArea.bottomAnchor),
      scrollView.leadingAnchor.constraint(equalTo: bandCard.leadingAnchor, constant: 12),
      scrollView.trailingAnchor.constraint(equalTo: bandCard.trailingAnchor, constant: -12),
      scrollTop,
      scrollBottom,
      panel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      panel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      panel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      panel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      panel.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
    ])
    applyPane(animated: false)
  }

  /// 上の行。左にキーボードを下げるボタン、右に面の小さな切替（音声入力・キーボード）。録音中は切替の代わりに経過時間を出す
  private func buildHeader(in root: UIView) {
    dismissButton.addAction(
      UIAction { [weak self] _ in self?.dismissFromHeader() }, for: .touchUpInside)
    paneTrack.backgroundColor = UtterPalette.segmentTrack
    paneTrack.layer.cornerRadius = 22
    paneTrack.translatesAutoresizingMaskIntoConstraints = false
    let buttons = UIStackView(arrangedSubviews: [paneVoiceButton, paneKeysButton])
    buttons.axis = .horizontal
    buttons.spacing = 2
    buttons.translatesAutoresizingMaskIntoConstraints = false
    paneTrack.addSubview(buttons)
    let spacer = UIView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    bandElapsedLabel.isHidden = true
    for view in [
      dismissButton, spacer, bandElapsedLabel, inputStyleSwitch, keysMicButton, openHostAppButton,
      paneTrack,
    ] {
      headerRow.addArrangedSubview(view)
    }
    headerRow.axis = .horizontal
    headerRow.alignment = .center
    headerRow.spacing = Self.headerSpacing
    // 左端のボタンと伸びる余白の間は空けない（余白の両側で2つぶん空けると、狭い iPhone で上の行が収まらない）
    headerRow.setCustomSpacing(0, after: dismissButton)
    headerRow.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(headerRow)
    // 録音中は切替を隠す。幅0とぶつからないよう、ボタンの幅は必須にしない
    let widths = [
      paneVoiceButton.widthAnchor.constraint(equalToConstant: Self.paneButtonWidth),
      paneKeysButton.widthAnchor.constraint(equalToConstant: Self.paneButtonWidth),
      openHostAppButton.widthAnchor.constraint(equalToConstant: 44),
      openHostAppButton.heightAnchor.constraint(equalToConstant: 44),
      dismissButton.widthAnchor.constraint(equalToConstant: 44),
      dismissButton.heightAnchor.constraint(equalToConstant: 44),
      keysMicButton.widthAnchor.constraint(equalToConstant: 44),
      keysMicButton.heightAnchor.constraint(equalToConstant: 44),
    ]
    for constraint in widths { constraint.priority = .almostRequired }
    NSLayoutConstraint.activate(
      widths + [
        headerRow.leadingAnchor.constraint(
          equalTo: root.leadingAnchor, constant: Self.headerLeadingInset),
        headerRow.trailingAnchor.constraint(
          equalTo: root.trailingAnchor, constant: -Self.headerTrailingInset),
        headerRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
        headerRow.heightAnchor.constraint(equalToConstant: 44),
        paneTrack.heightAnchor.constraint(equalToConstant: 44),
        buttons.leadingAnchor.constraint(equalTo: paneTrack.leadingAnchor, constant: 3),
        buttons.trailingAnchor.constraint(equalTo: paneTrack.trailingAnchor, constant: -3),
        buttons.topAnchor.constraint(equalTo: paneTrack.topAnchor, constant: 3),
        buttons.bottomAnchor.constraint(equalTo: paneTrack.bottomAnchor, constant: -3),
      ])
    paneVoiceButton.addAction(
      UIAction { [weak self] _ in self?.switchPane(to: .voice) }, for: .touchUpInside)
    paneKeysButton.addAction(
      UIAction { [weak self] _ in self?.switchPane(to: .keys) }, for: .touchUpInside)
  }

  /// 音声入力の面の下の行。キーボードの面へ移らなくても、切り替え・改行はできる（1文字消すはマイクの右）
  private func buildVoiceKeysRow() {
    voiceKeysRow.axis = .horizontal
    voiceKeysRow.alignment = .center
    voiceKeysRow.spacing = 6
    let spacer = UIView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    bandCaptionLabel.textAlignment = .center
    bandCaptionLabel.setContentHuggingPriority(
      UILayoutPriority(UILayoutPriority.defaultLow.rawValue - 1), for: .horizontal)
    for view in [
      voiceGlobeButton, recentHistoryButton, bandCaptionLabel, spacer, voiceNewlineButton,
    ] {
      voiceKeysRow.addArrangedSubview(view)
    }
    recentHistoryButton.isHidden = true
    recentHistoryButton.addAction(
      UIAction { [weak self] _ in
        guard let self else { return }
        showsRecentHistory.toggle()
        render()
      }, for: .touchUpInside)
    // 隠すキー（録音中の改行、地球儀）が幅0とぶつからないよう、大きさの制約は必須にしない
    let sizes = [
      voiceGlobeButton.widthAnchor.constraint(equalToConstant: 46),
      voiceGlobeButton.heightAnchor.constraint(equalToConstant: 46),
      voiceNewlineButton.widthAnchor.constraint(equalToConstant: 46),
      voiceNewlineButton.heightAnchor.constraint(equalToConstant: 46),
      recentHistoryButton.widthAnchor.constraint(equalToConstant: 46),
      recentHistoryButton.heightAnchor.constraint(equalToConstant: 46),
    ]
    for constraint in sizes { constraint.priority = .almostRequired }
    NSLayoutConstraint.activate(sizes + [voiceKeysRow.heightAnchor.constraint(equalToConstant: 50)])
    voiceGlobeButton.addTarget(
      self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    voiceDeleteButton.addAction(
      UIAction { [weak self] _ in self?.textDocumentProxy.deleteBackward() }, for: .touchUpInside)
    voiceNewlineButton.addAction(
      UIAction { [weak self] _ in self?.textDocumentProxy.insertText("\n") }, for: .touchUpInside)
  }

  /// 録音中・認識中のカード。音声入力の面の中で、状態のカードと入れ替える。
  /// 上に案内または波形、下に止めるボタン（中央）とやめるボタン（左端）を置く
  private func buildBusyCard() {
    busyCard.isHidden = true
    bandTitleLabel.textAlignment = .center
    bandWaveformView.barColor = UtterPalette.accent
    bandWaveformView.isHidden = true

    bandStopButton.translatesAutoresizingMaskIntoConstraints = false
    bandButtonArea.addSubview(bandStopButton)
    bandButtonArea.addSubview(bandCancelButton)

    // 途中の文字は新しい部分が見えるよう、収まらなければ先頭を省く
    bandTranscriptLabel.numberOfLines = 2
    bandTranscriptLabel.lineBreakMode = .byTruncatingHead
    bandTranscriptLabel.textAlignment = .center
    bandTranscriptLabel.isHidden = true
    let content = UIStackView(arrangedSubviews: [
      bandTitleLabel, bandTranscriptLabel, bandWaveformView, bandButtonArea,
    ])
    content.axis = .vertical
    content.spacing = 10
    content.translatesAutoresizingMaskIntoConstraints = false
    busyCard.addSubview(content)
    // 隠したとき（スタックが高さ0にする）とぶつからないよう、縦の制約は必須にしない
    let vertical = [
      content.topAnchor.constraint(equalTo: busyCard.topAnchor, constant: 8),
      content.bottomAnchor.constraint(lessThanOrEqualTo: busyCard.bottomAnchor, constant: -8),
      bandStopButton.heightAnchor.constraint(equalToConstant: 60),
      bandCancelButton.heightAnchor.constraint(equalToConstant: 46),
      bandWaveformView.heightAnchor.constraint(equalToConstant: 40),
    ]
    for constraint in vertical { constraint.priority = .almostRequired }
    NSLayoutConstraint.activate(
      vertical + [
        content.leadingAnchor.constraint(equalTo: busyCard.leadingAnchor, constant: 12),
        content.trailingAnchor.constraint(equalTo: busyCard.trailingAnchor, constant: -12),
        bandStopButton.centerXAnchor.constraint(equalTo: bandButtonArea.centerXAnchor),
        bandStopButton.topAnchor.constraint(equalTo: bandButtonArea.topAnchor),
        bandStopButton.bottomAnchor.constraint(equalTo: bandButtonArea.bottomAnchor),
        bandStopButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 168),
        bandStopButton.leadingAnchor.constraint(
          greaterThanOrEqualTo: bandCancelButton.trailingAnchor, constant: 8),
        bandCancelButton.leadingAnchor.constraint(equalTo: bandButtonArea.leadingAnchor),
        bandCancelButton.centerYAnchor.constraint(equalTo: bandButtonArea.centerYAnchor),
        bandCancelButton.widthAnchor.constraint(equalToConstant: 46),
      ])
    bandCancelButton.addAction(
      UIAction { [weak self] _ in
        guard let self, let standby else { return }
        Task { await standby.cancel() }
      }, for: .touchUpInside)
    bandStopButton.addAction(
      UIAction { [weak self] _ in self?.tapMic() }, for: .touchUpInside)
  }

  // MARK: 面の切り替え

  @objc private func handlePaneSwipe(_ gesture: UISwipeGestureRecognizer) {
    switchPane(to: gesture.direction == .left ? .keys : .voice)
  }

  /// 録音中・処理中は面を切り替えない（キーボードを閉じると録音を捨てるため、操作を音声入力の面に留める）
  private func switchPane(to target: Pane) {
    guard target != pane, !paneLocked else { return }
    leaveTextPaneIfNeeded()
    pane = target
    applyPane(animated: true)
  }

  /// 文字の面から離れる前に、入力中の文字を今表示しているまま確定する（未確定のまま音声の面に移らない）
  private func leaveTextPaneIfNeeded() {
    guard pane == .keys else { return }
    textPane.commitComposition()
  }

  /// - Parameter resetsInputTarget: 文字の面に移るときに、入力先をホストの入力欄に戻すか。面は変えずに描き直すだけなら `false`
  private func applyPane(animated: Bool, resetsInputTarget: Bool = true) {
    if let appliedPane, appliedPane.pane == pane, appliedPane.locked == paneLocked { return }
    appliedPane = (pane, paneLocked)
    if animated {
      let transition = CATransition()
      transition.type = .push
      transition.subtype = pane == .keys ? .fromRight : .fromLeft
      transition.duration = 0.25
      transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
      paneArea.layer.add(transition, forKey: "pane")
    }
    voicePane.isHidden = pane != .voice
    textPane.view.isHidden = pane != .keys
    // 文字の面に移るたびに、書き込み先の入力欄を渡し直す
    if pane == .keys {
      textPane.useInputField(textDocumentProxy, resetsInputTarget: resetsInputTarget)
    }
    Self.stylePaneButton(paneVoiceButton, selected: pane == .voice)
    Self.stylePaneButton(paneKeysButton, selected: pane == .keys)
    paneKeysButton.isEnabled = !paneLocked
    // 録音中・処理中は切り替えられないので、切替を隠す（録音中は代わりに経過時間を出す）
    paneTrack.isHidden = paneLocked
    dismissButton.isHidden = paneLocked
    renderInputStyleButton()
  }

  /// 本体アプリを開くボタン。録音中・処理中は開かない（開くとキーボードが閉じて録音を捨てうる）。
  /// 文字の面では、上の行に全部が収まらない幅（`keysHeaderContentWidth` より狭い）なら隠す（本体アプリは音声入力の面から開ける）
  private func renderHeaderButtons() {
    openHostAppButton.isHidden =
      !canOpenHostApp || paneLocked || (pane == .keys && isHeaderNarrow)
  }

  /// キーボードを下げる。入力中の文字は表示のまま確定してから下げる
  private func dismissFromHeader() {
    guard !paneLocked else { return }
    leaveTextPaneIfNeeded()
    dismissKeyboard()
  }

  /// 入力方式のスイッチと文字の面のマイクは、文字の面のときだけ出す。スイッチは今の方式の側を塗る。
  /// マイクは話せる入力欄だけに出す（制限のある入力欄では録音しない, iOS-09）
  private func renderInputStyleButton() {
    inputStyleSwitch.isHidden = pane != .keys || paneLocked
    keysMicButton.isHidden =
      pane != .keys || paneLocked || !currentInputField().restrictions.isEmpty
    renderHeaderButtons()
    let current = AzooKeyInputSettings.inputStyle
    Self.styleInputStyleSegment(flickStyleButton, selected: current == .flick)
    Self.styleInputStyleSegment(romanStyleButton, selected: current == .roman)
  }

  /// 入力方式を選び、覚える（本体アプリの設定を後から変えたら、そちらを使う）。
  /// 今の方式を選んだときも、日本語の配列をその方式で出し直す（azooKey のタブバーのローマ字・英字のタブなどで、
  /// スイッチと違う配列を出していても戻れるように。覚え直しはしない）
  private func chooseInputStyle(_ style: KeyboardInputStyle) {
    guard pane == .keys, !paneLocked else { return }
    AzooKeyInputSettings.chooseInputStyle(style)
    textPane.showJapaneseLayout()
    renderInputStyleButton()
  }

  // MARK: マイクの行と録音中のカード

  /// マイクの行（話せる状態・待機していない・入れた直後）。録音中・認識中は録音中のカードが代わる
  private func renderMicRow(_ state: KeyboardStandbyState, visible: Bool) {
    var isBusyState = false
    switch state {
    case .starting, .recording, .processing: isBusyState = true
    default: break
    }
    micRow.isHidden = !visible || isBusyState
    guard visible else { return }
    // 入れた文章をまだ取り消せるときだけ出す
    undoInsertionButton.isHidden = textInserter.lastInsertedText == nil
    micCheckView.isHidden = true
    micDotView.isHidden = false
    micSubtitleLabel.isHidden = true
    switch state {
    case .unavailable:
      // 待機していない: 本体アプリを開いて待機を始めてもらう
      micDotView.backgroundColor = UtterPalette.idleDot
      micTitleLabel.text = "まだ話せません"
      // 開く URL を設定していない・開けなかったときは、開けると書かない（手動で切り替える案内を出す）
      micSubtitleLabel.text = KeyboardMessages.standbyStartHint
      micSubtitleLabel.isHidden = configuration.hostAppURLScheme == nil || hostAppOpenFailed
      Self.applyStyle(micButton, title: "utter を開いて待機", style: .accentPill, symbol: nil)
    case .inserted:
      micCheckView.isHidden = false
      micDotView.isHidden = true
      micTitleLabel.text = "入れました・続けて話せます"
      Self.applyStyle(
        micButton, title: nil, style: .pill, symbol: "mic.fill", accessibilityLabel: "続けて話す")
    default:
      micDotView.backgroundColor = UtterPalette.accent
      micTitleLabel.text = "タップして話す"
      Self.applyStyle(
        micButton, title: nil, style: .pill, symbol: "mic.fill", accessibilityLabel: "話す")
    }
  }

  /// 録音中・認識中のカード。表示している間は状態のカードを隠し、面をキーボードへ切り替えない
  private func renderBusyCard(_ state: KeyboardStandbyState, visible: Bool) {
    var showsCard = false
    switch state {
    case .starting:
      showsCard = visible
      bandTitleLabel.text = "開始しています…"
      bandTitleLabel.isHidden = false
      bandElapsedLabel.isHidden = true
      bandCancelButton.isHidden = false
      Self.applyStyle(bandStopButton, title: "止めて入れる", style: .pill, symbol: "stop.fill")
      bandStopButton.isEnabled = false
      bandStopButton.alpha = 0.4
      // 開始の待ちのうちに閉じたら、設定によらず取り消す
      bandCaptionLabel.text = KeyboardMessages.recordingCaption(keepsRecordingWhenClosed: false)
      recordingStartedAt = nil
    case .recording:
      showsCard = visible
      // 引き継いだ録音は、本体アプリが録音を始めた時刻から数える（上限までの残りを正しく出す）
      if recordingStartedAt == nil {
        recordingStartedAt = standby?.resumedCaptureStartedAt ?? Date()
      }
      // 声で直す・Compose のときは、話す内容が指示だと示す
      let revising = standby?.isRevising ?? false
      let composing = standby?.isComposing ?? false
      bandTitleLabel.text =
        composing ? KeyboardMessages.composeRecordingTitle : KeyboardMessages.revisionRecordingTitle
      bandTitleLabel.isHidden = !(revising || composing)
      bandElapsedLabel.isHidden = false
      bandCancelButton.isHidden = false
      Self.applyStyle(
        bandStopButton,
        title: composing ? "もう一度タップして終了" : revising ? "止めて直す" : "止めて入れる",
        style: .pill, symbol: composing ? "pencil" : "stop.fill")
      bandStopButton.isEnabled = !isBusy
      bandStopButton.alpha = 1
      bandCaptionLabel.text =
        standby?.isStreamingStopped == true
        ? KeyboardMessages.streamingStoppedCaption
        : KeyboardMessages.recordingCaption(
          keepsRecordingWhenClosed: standby?.keepsRecordingWhenClosed ?? false)
      updateBandElapsed()
    case .processing:
      showsCard = visible
      recordingStartedAt = nil
      bandTitleLabel.text =
        (standby?.isComposing ?? false)
        ? KeyboardMessages.composeProcessingTitle
        : (standby?.isRevising ?? false) ? "直しています…" : "文字にしています…"
      bandTitleLabel.isHidden = false
      bandElapsedLabel.isHidden = true
      bandCancelButton.isHidden = true
      // 処理中は押せない。進んでいることだけを示す
      Self.applyStyle(
        bandStopButton, title: "•••", style: .mutedPill, symbol: nil, accessibilityLabel: "文字にしています"
      )
      bandStopButton.isEnabled = false
      bandStopButton.alpha = 1
      bandCaptionLabel.text = KeyboardMessages.processingCaption
    default:
      recordingStartedAt = nil
      bandElapsedLabel.isHidden = true
    }
    // 録音中だけ、本体アプリが書いた音量を波形に描く
    if showsCard, case .recording(let sessionID) = state {
      bandWaveformView.isHidden = false
      startLevelLoop(sessionID)
    } else {
      bandWaveformView.isHidden = true
      stopLevelLoop()
    }
    paneLocked = showsCard
    if showsCard, pane != .voice {
      leaveTextPaneIfNeeded()
      pane = .voice
    }
    busyCard.isHidden = !showsCard
    bandCard.isHidden = showsCard
    // 録音中・処理中の下の行は、地球儀と注意書きだけにする
    voiceDeleteButton.isHidden = showsCard
    voiceNewlineButton.isHidden = showsCard
    bandCaptionLabel.isHidden = !showsCard
    applyPane(animated: false)
  }

  /// 録音中の経過時間（0:07 の形）。キーボードが録音を始めたと知った時刻から数える
  private func updateBandElapsed() {
    guard let startedAt = recordingStartedAt else { return }
    let seconds = max(0, Int(Date().timeIntervalSince(startedAt)))
    bandElapsedLabel.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  /// 本体アプリを開くための画面を重ねる。大きさを持たないため、キーボードの見た目は変わらない
  private func addHostAppOpener(to root: UIView) {
    let opener = UIHostingController(rootView: HostAppOpenerView(request: hostAppOpenRequest))
    opener.view.translatesAutoresizingMaskIntoConstraints = false
    opener.view.backgroundColor = .clear
    opener.view.isUserInteractionEnabled = false
    addChild(opener)
    root.addSubview(opener.view)
    opener.didMove(toParent: self)
    NSLayoutConstraint.activate([
      opener.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      opener.view.topAnchor.constraint(equalTo: root.topAnchor),
      opener.view.widthAnchor.constraint(equalToConstant: 0),
      opener.view.heightAnchor.constraint(equalToConstant: 0),
    ])
  }

  private static func makeLabel() -> UILabel {
    let label = UILabel()
    label.numberOfLines = 0
    label.font = .systemFont(ofSize: 13)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = UtterPalette.secondaryText
    return label
  }

  /// 録音中のカードと下の行の文字
  private static func makeBandLabel(
    size: CGFloat, bold: Bool = false, color: UIColor = UtterPalette.text,
    monospaced: Bool = false
  ) -> UILabel {
    let label = UILabel()
    label.numberOfLines = 0
    label.font =
      monospaced
      ? .monospacedDigitSystemFont(ofSize: size, weight: .regular)
      : .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    label.textColor = color
    return label
  }

  /// accent・strong・large・outline は角丸の四角、pill・accentPill・mutedPill は丸い端のボタン
  private enum ButtonStyle { case accent, strong, large, outline, pill, accentPill, mutedPill }

  private static func makeActionButton(title: String, style: ButtonStyle) -> UIButton {
    let button = UIButton(configuration: .plain())
    applyStyle(button, title: title, style: style, symbol: nil)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return button
  }

  /// ボタンの見た目（青・濃い色・大きな濃い色・枠だけ・丸い端）。タップ領域は 44pt 以上。
  /// 文字のないボタン（アイコンだけ）は `accessibilityLabel` を渡す
  private static func applyStyle(
    _ button: UIButton, title: String?, style: ButtonStyle, symbol: String?,
    accessibilityLabel: String? = nil
  ) {
    let isPill = style == .pill || style == .accentPill || style == .mutedPill
    var configuration = UIButton.Configuration.filled()
    configuration.title = title
    configuration.image = symbol.flatMap {
      UIImage(
        systemName: $0,
        withConfiguration: UIImage.SymbolConfiguration(
          pointSize: isPill && title == nil ? 24 : 17, weight: .semibold))
    }
    configuration.imagePadding = 8
    if isPill {
      configuration.cornerStyle = .capsule
    } else {
      configuration.cornerStyle = .fixed
      configuration.background.cornerRadius = style == .outline || style == .accent ? 10 : 14
    }
    // 枠だけのボタンは横に並べるため、左右の余白を詰める
    let horizontalInset: CGFloat = style == .outline ? 8 : 20
    configuration.contentInsets = NSDirectionalEdgeInsets(
      top: 10, leading: horizontalInset, bottom: 10, trailing: horizontalInset)
    let font = UIFont.systemFont(
      ofSize: style == .large ? 20 : style == .strong || isPill ? 17 : 15,
      weight: style == .outline ? .regular : .bold)
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var attributes = $0
      attributes.font = font
      return attributes
    }
    switch style {
    case .accent, .accentPill:
      configuration.baseBackgroundColor = UtterPalette.accent
      configuration.baseForegroundColor = UtterPalette.onAccent
    case .strong, .large, .pill:
      configuration.baseBackgroundColor = UtterPalette.strongFill
      configuration.baseForegroundColor = UtterPalette.onStrongFill
    case .mutedPill:
      configuration.baseBackgroundColor = UtterPalette.functionKey
      configuration.baseForegroundColor = UtterPalette.secondaryText
    case .outline:
      configuration.baseBackgroundColor = UtterPalette.card
      configuration.baseForegroundColor = UtterPalette.text
      configuration.background.strokeColor = UtterPalette.line
      configuration.background.strokeWidth = 1
    }
    button.configuration = configuration
    button.accessibilityLabel = accessibilityLabel ?? title
  }

  /// 丸いボタン（1文字消す・改行・やめる・地球儀）。アイコンだけで、名前は `accessibilityLabel` で読み上げる
  private static func makeRoundButton(
    symbol: String, accessibilityLabel: String, filled: Bool = true
  ) -> UIButton {
    var configuration = UIButton.Configuration.filled()
    configuration.image = UIImage(
      systemName: symbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: filled ? 18 : 22, weight: .medium))
    configuration.cornerStyle = .capsule
    configuration.baseBackgroundColor = filled ? UtterPalette.functionKey : .clear
    configuration.baseForegroundColor = UtterPalette.text
    let button = UIButton(configuration: configuration)
    button.accessibilityLabel = accessibilityLabel
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }

  // MARK: 上の行の寸法

  /// 上の行の左右の余白
  private static let headerLeadingInset: CGFloat = 18
  private static let headerTrailingInset: CGFloat = 10
  /// 上の行のボタンの間隔（左端のボタンと伸びる余白の間は空けない）
  private static let headerSpacing: CGFloat = 6
  /// 入力方式のスイッチの片側の幅
  private static let inputStyleSegmentWidth: CGFloat = 36
  /// 面の切替のボタンの幅
  private static let paneButtonWidth: CGFloat = 48
  /// 文字の面の上の行に、下げる・入力方式のスイッチ・マイク・utter を開く・面の切替を並べるのに要る幅。
  /// 44 + (2 + 36 + 2 + 36 + 2) + 44 + 44 + (3 + 48 + 2 + 48 + 3) + 間隔 6 × 4 = 338pt。
  /// 幅 375pt の iPhone（使える幅 347pt）でも収まり、これより狭いときは utter を開くを隠す
  private static let keysHeaderContentWidth: CGFloat =
    44 + (2 + inputStyleSegmentWidth * 2 + 2 + 2) + 44 + 44 + (3 + paneButtonWidth * 2 + 2 + 3)
    + headerSpacing * 4

  /// 入力方式のスイッチの片側。アイコンだけで、方式の名前は読み上げに使う
  private static func makeInputStyleSegment(symbol: String, style: KeyboardInputStyle) -> UIButton {
    let button = UIButton(configuration: .plain())
    button.configuration?.image = UIImage(
      systemName: symbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
    button.accessibilityLabel = KeyboardMessages.inputStyleName(style)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.widthAnchor.constraint(equalToConstant: inputStyleSegmentWidth).isActive = true
    styleInputStyleSegment(button, selected: false)
    return button
  }

  /// 今の方式の側は青で塗り、もう片側は薄くする（面の切り替えの灰色の塗りと見分ける）
  private static func styleInputStyleSegment(_ button: UIButton, selected: Bool) {
    guard var configuration = button.configuration else { return }
    configuration.baseForegroundColor = selected ? UtterPalette.accent : UtterPalette.secondaryText
    configuration.background.backgroundColor = selected ? UtterPalette.highlight : .clear
    configuration.background.cornerRadius = 16
    button.configuration = configuration
    if selected {
      button.accessibilityTraits.insert(.selected)
    } else {
      button.accessibilityTraits.remove(.selected)
    }
  }

  /// 上の切替のボタン（音声入力・キーボード）。アイコンだけで、名前は読み上げに使う
  private static func makePaneButton(title: String, symbol: String) -> UIButton {
    let button = UIButton(configuration: .plain())
    button.configuration?.image = UIImage(
      systemName: symbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
    button.accessibilityLabel = title
    button.translatesAutoresizingMaskIntoConstraints = false
    stylePaneButton(button, selected: false)
    return button
  }

  /// 選んでいる面は明るい丸の下地、選んでいない面は下地なしで薄い色
  private static func stylePaneButton(_ button: UIButton, selected: Bool) {
    guard var configuration = button.configuration else { return }
    configuration.baseForegroundColor = selected ? UtterPalette.text : UtterPalette.secondaryText
    configuration.background.backgroundColor = selected ? UtterPalette.key : .clear
    configuration.background.cornerRadius = 19
    button.configuration = configuration
    // 使えない（録音中）ことは isEnabled が伝える。選んでいるかだけを足し引きする
    if selected {
      button.accessibilityTraits.insert(.selected)
    } else {
      button.accessibilityTraits.remove(.selected)
    }
  }
}

extension KeyboardViewController: UIGestureRecognizerDelegate {
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    gestureRecognizer is UISwipeGestureRecognizer
  }

  /// 文字の面ではフリック入力と区別できないため、横になぞって面を切り替えない（上の切替か、上の行のマイクで移る）
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
  ) -> Bool {
    !(gestureRecognizer is UISwipeGestureRecognizer && pane == .keys)
  }
}

/// azooKey のつなぎ（Vendor/azooKey の `KeyboardActionManager`）が、キーボードの画面の親に求める操作
extension KeyboardViewController: KeyboardHostViewController {
  func makeChangeKeyboardButtonView<Extension: ApplicationSpecificKeyboardViewExtension>(
    size: CGFloat
  ) -> ChangeKeyboardButtonView<Extension> {
    ChangeKeyboardButtonView(selector: #selector(handleInputModeList(from:with:)), size: size)
  }

  /// カスタムタブの「アプリを開く」は使わない（カスタムタブは後の Issue。他アプリの URL スキームを開かない, iOS-03）
  func openApp(scheme: String) {}

  func prepareScreenHeight(for component: UpsideComponent?) {
    textPane.updateHeight(for: component)
  }

  func updateScreenHeight() {
    textPane.refreshHeight()
  }
}

extension UILayoutPriority {
  /// 必須より1つ低い。隠したビューの中身が、スタックの付ける0の大きさとぶつからないようにする
  fileprivate static let almostRequired = UILayoutPriority(999)
}
