import AppKit
import Foundation
import OSLog
import Observation
import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

/// アプリ全体で1つずつ持つ部品の組み立て（Composition Root）。
///
/// 録音（`AVAudioEngineRecorder`）→ STT Worker → 整形（`SessionRefinementPipeline`）→ 挿入（`InsertionExecutor`）→ HUD と
/// 入力履歴を `SessionCoordinator` でつなぎ、録音のショートカットとメニューの操作をそこへ渡す。
/// 設定画面でクラウド STT（#188, MVP 外。既定は無効）を選んだセッションは、STT Worker を通さずに
/// `CloudSpeechRecognitionPipeline` が作る `OpenAISpeechRecognizer` で認識する
/// （同意・OpenAI API キー・予算がそろったときだけ）。
/// 起動時の復旧と Edit Mode の指示の認識は、クラウド STT を選んでいても STT Worker を使う（音声をクラウドへ送らない）。
/// 整形と履歴は、設定画面・同意の画面・API キーの画面・辞書・入力履歴の画面と同じ保存先を読む。
/// 整形の OpenAI API キー方式（#58）は、クラウド STT と同じ OpenAI API キーを使う。
/// セッションと整形の送信は、6章の区間を名前だけの Signpost（`SignpostPerfIntervals`）で出す（#52）。
/// 録音音声は一時保存し（`TemporaryAudioRetention`）、STT Worker の異常終了で認識をやり直し、
/// 起動時には前回の終了前に残った音声の復旧を尋ねる（`LaunchAudioRecovery`, 7章, AC-10）。保持期限は設定画面で選び、起動時の値を使う。
/// 復旧した音声の整形はローカルだけで行い、整形モードは設定画面の保存値を使う（起動時はクラウドへ送らない）。
/// セッションの状態が変わるたびにショートカットへ知らせ、Esc の捕捉（REC-01）をセッション中だけ有効にする。
/// 処理中にもう一度ショートカットを押したとき、設定で確認を選んでいれば `SessionCancelConfirmation` でキャンセルするかを確かめる（REC-06）。
/// 録音の設定（録音ショートカット・録音の操作方式・最大録音時間・入力モード）は起動時に保存値を読み、
/// 設定画面で変わったら次のセッションから使う（`followRecordingSettings`）。
/// 端末の状態（メモリ圧迫・低電力モード・電源）は起動から終了まで監視し、STT Worker へ送る（`DeviceResourceMonitoring`, 6章, AC-11）。
/// 入力モードが Realtime Direct（AC-15, MVP 外。既定は Instant）のセッションは、
/// 挿入と同じ `AccessibilityInsertionTarget` を使う `RealtimeDirectWriter` で認識の途中経過を書き込む。
/// 使えるかは入力欄ごとに自動で判定し、除外リスト（`RealtimeDirectExclusions.known`）のアプリでは使わない。
/// Edit Mode（AC-14）は録音のセッションと同じ録音・STT Worker・API キー・データベースを使い、`EditModeController` で
/// 録音のセッションと1つずつ調停する。Edit Mode のショートカットは録音とは別のキーで、未割り当て（既定）なら何も登録しない。
@MainActor
@Observable
final class AppComposition {
  let hud: HUDController
  /// 画面の隅のペット（#321）。設定の画面で変えたときに読み直す（#319・#332）
  let petCorner: PetCornerPresenter
  let session: SessionCoordinator
  let shortcuts: ShortcutCoordinator
  /// 起動時の復旧。一時音声の保存先を作れなければ `nil`（保存も復旧もしない）
  let launchRecovery: LaunchAudioRecovery?
  /// 端末の状態の監視（6章, AC-11）。録音・認識の有無に関わらず動かす。
  /// STT Worker の認識器を作らないとき（エンジンが未選択、接続先の Bundle ID が取れない）は、送り先がないため監視もしない（`nil`）
  let resourceMonitoring: DeviceResourceMonitoring?
  /// 使う STT エンジン。未選択なら `nil`（`selectedEngine()`）。設定画面の「音声入力」タブに出す
  let sttEngine: STTEngineKind?
  /// Edit Mode の流れ（AC-14）。メニューのキャンセル・元に戻すに使う
  let editMode: EditModeController
  /// Edit Mode のショートカットの登録（AC-14）。メニューの表示に使う
  let editModeShortcut: EditModeShortcut
  /// 翻訳の流れ（2.8節, #441）。メニューの元に戻す・閉じるに使う
  let translation: TranslationController
  /// 翻訳のショートカットの登録（TRN-01）。メニューの表示に使う
  let translationShortcut: FeatureShortcut
  /// 気軽に聞くの流れ（2.9節, #446）。メニューの閉じるに使う
  let ask: AskController
  /// 気軽に聞くのショートカットの登録（ASK-01）。メニューの表示に使う
  let askShortcut: FeatureShortcut
  /// 翻訳パネルから設定を開く口。ウィンドウを開ける画面（メニューバーのアイコン）がつなぐ
  let settingsOpener = PanelSettingsOpener()
  /// 録音と Edit Mode のショートカットを二重に登録しない順序で登録し直す（REC-02, AC-14）
  private let shortcutAssignments: ShortcutAssignments
  /// 処理中にもう一度ショートカットを押したときのキャンセルの確認（REC-06）
  let cancelConfirmation: SessionCancelConfirmation
  /// 円の月次予算をドルに直す為替レートを取る（AI-05 の macOS の例外）。円の予算がなければネットワークに出ない
  let exchangeRates: ExchangeRateRefresher

  /// - Parameters:
  ///   - claudeAPIKeyStore: Claude API キーの保存先（API キーの画面と同じもの, AC-12）
  ///   - openAIAPIKeyStore: OpenAI API キーの保存先（API キーの画面と同じもの）。クラウド STT（#188）と、
  ///     整形の送信先に OpenAI API キー方式（#58）を選んだときの整形が使う
  ///   - chatGPTAccount: Sign in with ChatGPT のアカウント（設定画面と同じもの, #50）。整形の送信先に選んだときだけ使う
  ///   - database: 辞書・推定費用の累計・入力履歴のデータベース（入力履歴の画面と同じもの）
  ///   - usage: 使用量と費用の統計の記録の口（AI-08。設定画面の「統計を消す」と同じもの）
  ///   - settingsStore: 設定の保存先（同意の画面と同じもの, AC-06）。同意の画面での撤回が同意の写し
  ///     （`AppSettingsStore.consentMirror`）に届き、整形・Edit Mode の送る直前の確認に反映される（#347）
  ///   - askHistoryGate: 質問の履歴の全削除の世代（設定画面で履歴をオフにして消すときと同じもの, ASK-08）
  ///   - translationHistoryGate: 翻訳の履歴の全削除の世代（設定画面の「履歴を消す」と同じもの, TRN-12）
  ///   - petGrowth: ペットの育成の記録（ペット画面と同じもの, PET-05）
  init(
    claudeAPIKeyStore: any APIKeyStore, openAIAPIKeyStore: any APIKeyStore,
    chatGPTAccount: ChatGPTAccountSession, database: AppDatabaseProvider,
    usage: UsageEventRecorder, settingsStore: AppSettingsStore,
    askHistoryGate: InputHistoryRemovalGate,
    translationHistoryGate: InputHistoryRemovalGate, petGrowth: PetGrowthModel
  ) {
    // HUD と画面の隅のペット（#321）に同じ表示内容を伝える
    let petCorner = PetCornerPresenter(
      settings: {
        let settings = settingsStore.load()
        return PetCornerSettings(settings: settings, look: petGrowth.look(for: settings.petID))
      },
      onMoved: { position in
        // 動かした位置だけを最新の設定に書く（#331）。保存できなくても、今回の起動の間は動かした位置に出す
        // （`PetCornerPresenter` が動かした位置を持つ）。失敗は記録だけ残す（位置は秘密情報ではないが、値は出さない）
        var settings = settingsStore.load()
        settings.petPosition = position
        do {
          try settingsStore.save(settings)
        } catch {
          AppLog.pet.error("ペットの位置を保存できませんでした")
        }
      })
    let hudPanel = HUDPanelPresenter(
      appearance: {
        let settings = settingsStore.load()
        return HUDAppearance(settings: settings, look: petGrowth.look(for: settings.petID))
      },
      cornerPetFrame: { [weak petCorner] in petCorner?.avoidanceFrame(for: $0) })
    // 進化などで姿が変わったら、画面の隅のペットを描き直す（PET-06）。HUD の横のペットは次に出すときに読む
    petGrowth.onLookChange = { [weak petCorner] in petCorner?.reloadSettings() }
    Task { await petGrowth.reload() }
    // ペットを動かしたら、表示中の HUD（右下の隅）を置き直す（REC-03）
    petCorner.onFrameChanged = { [weak hudPanel] in hudPanel?.cornerPetFrameDidChange() }
    let hud = HUDController(
      presenter: HUDPresenterGroup([hudPanel, petCorner]),
      scheduler: TaskHUDRefreshScheduler()
    )
    let preview = InsertionPreviewPanel()
    // 挿入と Realtime Direct は、録音開始時に記録した入力対象を同じ AX のアダプターで共有する（INS-01, AC-15）
    let target = AccessibilityInsertionTarget()
    let insertion = InsertionExecutor.system(preview: preview, target: target)
    let engine = Self.selectedEngine()
    self.sttEngine = engine
    // エンジンが選ばれていなければ STT Worker を作らない（SessionCoordinator が「音声認識が設定されていません」を表示する）
    let workerRecognizer = engine.flatMap { STTWorkerComposition.makeRecognizer(engine: $0) }
    // 録音・Edit Mode の認識は、本体アプリがモデルを取得済みのときだけ Worker に頼む（PERM-03）
    let recognizer = workerRecognizer.map {
      STTWorkerComposition.gatedByModelAvailability($0, engine: engine)
    }
    let openDatabase: @MainActor @Sendable () async throws -> UtterDatabase = {
      try await database.database()
    }
    let initialSettings = settingsStore.load()
    // 使用量と費用の統計（AI-08）。整形・クラウド STT・Edit の送信と音声入力の終わりで同じ口に記録する
    // 13 か月より古い統計を起動時に消す（記録の前にも消す）。待ち行列に積むだけで待たない
    usage.removeExpired()
    // 保持期限は起動時の設定の値を使う（起動時の整理で期限を過ぎたものを削除する, 7章）
    let audioStore = TemporaryAudioStoreQueue.applicationStore(
      retentionHours: initialSettings.temporaryAudioRetentionHours)
    let audioQueue = audioStore.map(TemporaryAudioStoreQueue.init)
    let sessionSettings = Self.sessionSettings(from: initialSettings)
    // 録音は同時に1つだけのため、録音のセッションと Edit Mode で同じものを使う。
    // 入力感度（REC-07）は録音を始めるたびに保存済みの設定から読む（保存の直後に始めた録音にも効かせるため）
    let recorder = AVAudioEngineRecorder(
      inputSensitivity: { AppSettingsStore(defaults: .standard).load().inputSensitivity })
    // 6章の区間を名前だけの Signpost で出す（#52）。記録していなければほぼ無コストのため、ビルド構成によらず常に出す
    let measurer = SignpostPerfIntervals()
    let inputHistory = InputHistoryRecorder.standard(database: openDatabase)
    // 保存期間を過ぎた入力履歴を起動時に消す（7章。既定は無期限で消さない）
    Task { await inputHistory.removeExpired() }
    let refinement = SessionRefinementPipeline(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, database: openDatabase,
      chatGPTAccount: chatGPTAccount, openAIAPIKeyStore: openAIAPIKeyStore, measurer: measurer,
      usage: usage)
    let session = SessionCoordinator(
      configuration: sessionSettings.configuration,
      recorder: recorder,
      recognizer: recognizer,
      refiner: refinement,
      inputMode: sessionSettings.inputMode,
      sounds: SystemSessionSoundPlayer(),
      playsSounds: sessionSettings.playsSounds,
      inserter: SystemSessionInserter(executor: insertion.executor, inspector: insertion.inspector),
      history: inputHistory,
      hud: hud,
      deadlineScheduler: TaskHUDRefreshScheduler(),
      audioRetention: audioQueue.map(TemporaryAudioRetention.init),
      recognitionRecovery: workerRecognizer.map(STTWorkerRecognitionRecovery.init),
      cloudRecognition: CloudSpeechRecognitionPipeline(
        settingsStore: settingsStore, apiKeyStore: openAIAPIKeyStore, database: openDatabase,
        usage: usage),
      realtimeDirect: RealtimeDirectWriter.system(
        target: target, preview: preview,
        // サイト単位の識別を許可しているときだけ、表示中のサイトを読む（CTX-02）
        site: { app in
          guard AppSettingsStore(defaults: .standard).load().siteIdentificationAllowed else {
            return nil
          }
          return AccessibilitySiteHostReader().siteHost(inFrontmostApp: app)
        },
        sensitivePolicy: Self.savedSensitivePolicy,
        conversion: { await refinement.directConversion() }),
      sensitivePolicy: Self.savedSensitivePolicy,
      measurer: measurer,
      appDisplayName: Self.appDisplayName,
      usage: usage)
    self.hud = hud
    self.petCorner = petCorner
    self.session = session
    session.onDictationInserted = { petGrowth.recordInput(characterCount: $0) }
    let retentionPolicy = ModelRetentionPolicy.fromSettings(initialSettings)
    let resourceMonitoring = workerRecognizer.flatMap { recognizer in
      retentionPolicy.map {
        STTWorkerComposition.makeResourceMonitoring(for: recognizer, policy: $0)
      }
    }
    self.resourceMonitoring = resourceMonitoring
    resourceMonitoring?.start()
    Self.stopAtTermination(resourceMonitoring)
    Self.followRetentionSetting(resourceMonitoring, from: retentionPolicy)
    let launchRecovery = audioQueue.map {
      LaunchAudioRecovery(
        queue: $0, recognizer: recognizer,
        refinementMode: RefinementMode(initialSettings.refinementMode),
        prompt: AudioRecoveryAlert(retentionHours: initialSettings.temporaryAudioRetentionHours),
        preview: preview, gate: session)
    }
    self.launchRecovery = launchRecovery
    // セッションの保存より先に整理と候補の取得をキューに積む（起動後に録音した音声を候補に含めない）
    launchRecovery?.start()
    let shortcutSetting = GlobalShortcutSetting.fromSettings(initialSettings)
    // 録音と Edit Mode のショートカットは1つの登録者で登録する
    let registrar = CarbonHotKeyRegistrar()
    let cancelConfirmation = SessionCancelConfirmation(
      presenter: CancelConfirmationPanel(),
      phase: { [weak session] in session?.phase ?? .idle },
      session: { [weak session] in session?.activeSession?.id },
      cancel: { [weak session] in session?.cancel() })
    self.cancelConfirmation = cancelConfirmation
    // 処理中の HUD の「キャンセル（入れません）」。押す間に入れ始めた・次の録音を始めたときは何もしない（REC-03）
    hudPanel.onCancel = { [weak session] in
      guard let session, session.phase == .recognizing || session.phase == .refining else { return }
      session.cancel()
    }
    let shortcuts = ShortcutCoordinator(
      setting: shortcutSetting,
      registrar: registrar,
      currentPhase: { [weak session] in session?.phase ?? .idle },
      perform: { [weak session, weak cancelConfirmation] command in
        // キャンセルの確認は確認の画面で答えてからキャンセルする（REC-06）
        if command == .confirmCancel {
          cancelConfirmation?.request()
        } else {
          session?.perform(command)
        }
      })
    self.shortcuts = shortcuts
    // 認識の完了・自動停止・メニューの操作など、ショートカット以外で状態が変わったときも
    // Esc の捕捉をセッション中だけ有効にする（REC-01）。処理が終わったらキャンセルの確認を閉じる
    session.onPhaseChange = { [weak shortcuts, weak cancelConfirmation] in
      shortcuts?.sessionPhaseDidChange()
      cancelConfirmation?.sessionPhaseDidChange()
    }

    let editMode = Self.makeEditMode(
      session: session, recorder: recorder, recognizer: recognizer,
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, database: openDatabase,
      usage: usage, preview: preview)
    self.editMode = editMode
    // Fn＋キー（Fn＋J 等）の機能のショートカットは、アクセシビリティのイベントタップで受けて止める（#469）。
    // 止めたキーは録音の Fn 単独の判定にも渡し、Fn＋キーで録音が始まらないようにする
    let chordRegistrar = FunctionChordRegistrar(
      tapFactory: CGKeyEventTapFactory(), permissions: SystemEventTapPermissions(),
      onConsumedKey: { [weak shortcuts] in shortcuts?.noteKeyConsumedByChord($0) })
    let editModeShortcut = EditModeShortcut(
      registrar: registrar, systemShortcuts: SystemShortcuts.loadEnabledBindings,
      onPress: { [weak editMode] in editMode?.toggle() }, chordRegistrar: chordRegistrar)
    self.editModeShortcut = editModeShortcut
    // 録音は ShortcutCoordinator の作成時に登録済み。Edit Mode は未割り当て（既定）なら何も登録しない
    let settingsOpener = self.settingsOpener
    // 翻訳と聞くは、録音・Edit Mode・互いと同じ調停で1つずつにする（#438）
    let panelArbiter = PanelFeatureArbiter(gate: session)
    let imageTextPreparation = TranslationImageTextPreparation(reader: VisionImageTextReader())
    let translation = Self.makeTranslation(
      arbiter: panelArbiter, settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore,
      database: openDatabase, usage: usage, preview: preview,
      historyGate: translationHistoryGate, imageTextPreparation: imageTextPreparation,
      openSettings: { [weak settingsOpener] in settingsOpener?.open($0) },
      openHome: { [weak settingsOpener] in settingsOpener?.openHome() })
    self.translation = translation
    let translationShortcut = FeatureShortcut(
      registrar: registrar, systemShortcuts: SystemShortcuts.loadEnabledBindings,
      onPress: { [weak translation] in translation?.toggle() },
      bindingID: FeatureShortcut.translationBindingID, label: "翻訳", chordRegistrar: chordRegistrar)
    self.translationShortcut = translationShortcut
    let ask = Self.makeAsk(
      arbiter: panelArbiter, settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore,
      database: openDatabase, usage: usage, preview: preview, historyGate: askHistoryGate,
      translation: translation,
      openSettings: { [weak settingsOpener] in settingsOpener?.open($0) })
    self.ask = ask
    let askShortcut = FeatureShortcut(
      registrar: registrar, systemShortcuts: SystemShortcuts.loadEnabledBindings,
      onPress: { [weak ask] in ask?.toggle() },
      bindingID: FeatureShortcut.askBindingID, label: "気軽に聞く", chordRegistrar: chordRegistrar)
    self.askShortcut = askShortcut
    // 翻訳・聞くはオフ（既定）・未割り当ての間は何も登録しない（#438）
    let shortcutAssignments = ShortcutAssignments.connect(
      recording: shortcuts, editMode: editModeShortcut, translation: translationShortcut,
      ask: askShortcut, initial: initialSettings)
    self.shortcutAssignments = shortcutAssignments
    Self.followRecordingSettings(
      session: session, assignments: shortcutAssignments, from: sessionSettings)
    Self.followChordPermissions(shortcutAssignments)
    let exchangeRates = ExchangeRateRefresher(
      store: settingsStore, source: FrankfurterExchangeRateSource())
    exchangeRates.start()
    self.exchangeRates = exchangeRates
    Self.removeExpiredAskHistory(database: openDatabase, gate: askHistoryGate)
    Self.removeExpiredTranslationHistory(database: openDatabase, gate: translationHistoryGate)
    if initialSettings.translationEnabled {
      Self.prepareImageTextReading { await imageTextPreparation.prepareAtLaunch() }
    }
    #if DEBUG
      InteractivePanelProbe.showIfRequested()
    #endif
  }

  /// Edit Mode の組み立て（AC-14）。選択範囲の読み取り・置き換えは挿入と同じ AX のアダプター、退避は挿入と同じパネルを使う。
  ///
  /// 送信は `EditModeRequestPipeline` が、整形と同じ設定・同意の画面・API キー・データベースを送るたびに読み直して行う。
  /// 機密入力の判定は、判定のたびに保存済みの除外アプリを読む（7章, AC-12）
  private static func makeEditMode(
    session: SessionCoordinator, recorder: any AudioRecorder,
    recognizer: (any SpeechRecognizer)?, settingsStore: AppSettingsStore,
    apiKeyStore: any APIKeyStore,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    usage: any UsageEventRecording, preview: InsertionPreviewPanel
  ) -> EditModeController {
    let target = AccessibilityInsertionTarget()
    let panel = EditModePanel(fallback: preview)
    let coordinator = EditModeCoordinator(
      inspector: target,
      field: target,
      permissions: SystemInsertionPermissions(),
      presenter: panel,
      clock: ContinuousInsertionClock(),
      sender: EditModeRequestPipeline(
        settingsStore: settingsStore, apiKeyStore: apiKeyStore, database: database,
        usage: usage),
      sensitivePolicy: savedSensitivePolicy)
    let controller = EditModeController(
      coordinator: coordinator, recorder: recorder, recognizer: recognizer, gate: session,
      presenter: panel)
    panel.onCommit = { [weak controller] in
      guard let controller else { return }
      Task { await controller.commit() }
    }
    panel.onCancel = { [weak controller] in controller?.cancel() }
    return controller
  }

  /// 翻訳の組み立て（2.8節, #441, TRN-12〜14）。選択範囲の読み取り・置き換えは Edit Mode と同じ AX のアダプター、
  /// 退避は挿入と同じパネルを使う。録音・Edit Mode・気軽に聞くとは `PanelFeatureArbiter` で調停する。
  ///
  /// 送信は `TranslationRequestPipeline` が、送るたびに設定・同意の写し・API キー・データベースを読み直して行う。
  /// 履歴は保存のたびに保存済みの設定を読み直し、オンのときだけ残す（TRN-12）。
  /// 機密入力の判定は、判定のたびに保存済みの除外アプリを読む（7章, AC-12）
  private static func makeTranslation(
    arbiter: PanelFeatureArbiter, settingsStore: AppSettingsStore, apiKeyStore: any APIKeyStore,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    usage: any UsageEventRecording, preview: InsertionPreviewPanel,
    historyGate: InputHistoryRemovalGate, imageTextPreparation: TranslationImageTextPreparation,
    openSettings: @escaping @MainActor (PanelSettingsDestination) -> Void,
    openHome: @escaping @MainActor () -> Void
  ) -> TranslationController {
    let target = AccessibilityInsertionTarget()
    let window = TranslationWindow(fallback: preview)
    let coordinator = TranslationCoordinator(
      inspector: target, field: target, permissions: SystemInsertionPermissions(),
      clock: ContinuousInsertionClock(), detector: NaturalLanguageDetector(),
      presenter: window,
      sender: TranslationRequestPipeline(
        settingsStore: settingsStore, apiKeyStore: apiKeyStore, database: database, usage: usage),
      speaker: SystemTranslationSpeaker(),
      history: TranslationHistoryAccessor(
        settings: { AppSettingsStore(defaults: .standard).load() }, database: database,
        removalGate: historyGate),
      usage: TranslationUsageReader(settings: { settingsStore.load() }, database: database),
      sensitivePolicy: savedSensitivePolicy)
    let controller = TranslationController(
      coordinator: coordinator, arbiter: arbiter, presenter: window)
    window.onClose = { [weak coordinator] in coordinator?.close() }
    coordinator.onOpen = {
      prepareImageTextReading { await imageTextPreparation.prepareOnOpen() }
    }
    controller.mainWindowContent = { [weak window] in
      window?.mainWindowView() ?? AnyView(EmptyView())
    }
    window.actions = TranslationPanelActions(
      translateText: { [weak coordinator] in coordinator?.translateTyped($0) ?? false },
      translateEditedSource: { [weak coordinator] in
        coordinator?.translateEditedSource($0) ?? false
      },
      translateTypedText: { [weak coordinator] text, options in
        coordinator?.translateTyped(
          text, situation: options.situation, writingStyle: options.writingStyle) ?? false
      },
      updateWritingStyles: { [weak coordinator] in coordinator?.setWritingStyles($0) },
      translateConversation: { [weak coordinator] text, options in
        coordinator?.translateConversation(
          text, situation: options.situation, writingStyle: options.writingStyle) ?? false
      },
      replyToConversation: { [weak coordinator] in coordinator?.replyToConversation($0) ?? false },
      copyConversationReply: { [weak coordinator] in
        if coordinator?.copyConversationReply() == false { NSSound.beep() }
      },
      proofreadText: { [weak coordinator] in
        coordinator?.proofreadTyped($0, situation: $1) ?? false
      },
      startNew: { [weak coordinator] in coordinator?.startNew() },
      openHistory: { [weak coordinator] in coordinator?.openHistory($0) },
      deleteHistory: { [weak coordinator] in coordinator?.deleteHistory($0) },
      undoDeleteHistory: { [weak coordinator] in coordinator?.undoDeleteHistory() },
      continuePage: { [weak coordinator] in coordinator?.continuePage() },
      cancelTranslation: { [weak coordinator] in coordinator?.cancelTranslation() },
      select: { [weak coordinator] in coordinator?.select($0) },
      selectNext: { [weak coordinator] in coordinator?.selectNext() },
      copy: { [weak coordinator] in
        if coordinator?.copySelected() == false { NSSound.beep() }
      },
      copySource: { [weak coordinator] in
        if coordinator?.copySource() == false { NSSound.beep() }
      },
      replace: { [weak controller] in
        guard let controller else { return }
        Task { await controller.replace() }
      },
      undo: { [weak controller] in
        guard let controller else { return }
        Task { await controller.undo() }
      },
      retry: { [weak coordinator] in coordinator?.retry() },
      confirmPageReading: { [weak coordinator] in coordinator?.confirmPageReading() },
      chooseTarget: { [weak coordinator] in coordinator?.chooseTarget($0) },
      speak: { [weak coordinator] in coordinator?.toggleSpeech($0) },
      adjust: { [weak coordinator] in coordinator?.adjust($0) },
      backTranslate: { [weak coordinator] in coordinator?.toggleBackTranslation($0) },
      selectResultTab: { [weak coordinator] in coordinator?.selectResultTab($0) },
      applySituation: { [weak coordinator] in coordinator?.applySituation($0) ?? false },
      clearSituation: { [weak coordinator] in coordinator?.clearSituation() },
      refreshSituations: { [weak coordinator] in coordinator?.refreshRecentSituations() },
      toggleKeyPhrases: { [weak coordinator] in coordinator?.toggleKeyPhrases() },
      setAdjustOptions: { [weak coordinator] in coordinator?.setAdjustOptions($0) },
      refreshAdjustOptions: { [weak coordinator] in coordinator?.refreshAdjustOptions() },
      askFollowUp: { [weak coordinator] in coordinator?.askFollowUp($0) ?? false },
      askSuggestion: { [weak coordinator] in coordinator?.askFollowUp($0) },
      stopFollowUp: { [weak coordinator] in coordinator?.stopFollowUp() },
      copyFollowUp: { [weak coordinator] in
        if coordinator?.copyFollowUpAnswer($0) == false { NSSound.beep() }
      },
      openSettings: { [weak coordinator] destination in
        // 設定の画面に移るため、パネルを閉じて録音の調停を終える
        coordinator?.close()
        openSettings(destination)
      },
      returnToApp: { [weak coordinator] in
        coordinator?.close()
        openHome()
      },
      close: { [weak coordinator] in coordinator?.close() })
    followRecentSituations(coordinator)
    // 設定画面から履歴を全部消したら、開いているウィンドウの一覧を読み直す。アプリの終了まで同じものを使うため、登録は解除しない
    _ = NotificationCenter.default.addObserver(
      forName: .translationHistoryRemovedAll, object: nil, queue: .main
    ) { [weak coordinator] _ in
      MainActor.assumeIsolated { coordinator?.reloadHistory() }
    }
    return controller
  }

  /// 保持期間を過ぎた翻訳の履歴を消す（起動時, TRN-12）。消せなくても起動は続ける（次の保存のときにも消す）
  private static func removeExpiredTranslationHistory(
    database: @escaping @MainActor () async throws -> UtterDatabase,
    gate: InputHistoryRemovalGate
  ) {
    Task {
      guard let opened = try? await database() else { return }
      let retention = AppSettingsStore(defaults: .standard).load().translationPreferences
        .historyRetention
      let store = TranslationHistoryStore(database: opened, removalGate: gate)
      _ = try? await Task.detached { try store.removeExpired(retention: retention, now: Date()) }
        .value
    }
  }

  /// 画像を翻訳（TRN-14）の文字認識を裏で準備する。準備が要らなければ何もしない
  private static func prepareImageTextReading(
    _ prepare: @escaping @MainActor () async -> Bool
  ) {
    Task(priority: .utility) {
      let started = ContinuousClock.now
      guard await prepare() else { return }
      let seconds = (ContinuousClock.now - started).components.seconds
      AppLog.translation.notice("画像の文字認識を準備しました: \(seconds, privacy: .public)秒")
    }
  }

  /// 設定画面で直近の状況（TRN-06・09, #442）を消したら、開いているパネルの候補にも映す。
  ///
  /// 設定は UserDefaults に保存されるため、その変更の通知で読み直す。パネルが開いていないとき・候補が変わらないときは何もしない
  private static func followRecentSituations(_ coordinator: TranslationCoordinator) {
    // アプリの終了まで登録したままにするため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { [weak coordinator] _ in
      MainActor.assumeIsolated {
        coordinator?.refreshRecentSituations()
        // 設定で履歴をオン・オフしたら、開いているウィンドウの一覧に映す（TRN-12）
        coordinator?.historySettingsChanged()
        // 設定画面で調整パネルの値（TRN-16）を変えたら、開いているウィンドウのパネルと下の入力欄に映す
        coordinator?.refreshAdjustOptions()
      }
    }
  }

  /// 聞くパネルで添えた選択テキストを翻訳へ渡せるか（ASK-09, #447）。設定と同意の画面を読むたびに読み直す。
  /// 翻訳の同意で決め、質問の同意では渡さない
  private static func askTranslationAvailability(settingsStore: AppSettingsStore)
    -> AskTranslationAvailability
  {
    // 同意は `ConsentSettingsController.currentConsent()` と同じく保存済みの設定から読む。設定は1回だけ読む
    let settings = settingsStore.load()
    guard settings.translationEnabled else { return .disabled }
    return settings.consentState.allows(.translation(.claude)) ? .available : .consentNotGranted
  }

  /// 気軽に聞くの組み立て（2.9節, #446）。選択テキストの読み取りは Edit Mode と同じ AX のアダプター、
  /// 回答の挿入は挿入と同じ部品とプレビューを使う。録音・Edit Mode・翻訳とは `PanelFeatureArbiter` で調停する。
  ///
  /// 開いたときの入力欄の記録は、選択テキストの読み取りとは別の AX のアダプターで持ち、挿入部品にも同じものを渡す
  /// （読み取りのたびに記録が入れ替わり、挿入先が消えたと判定しないため）。
  /// 送信は `AskRequestPipeline` が、送るたびに設定・同意の写し・API キー・データベースを読み直して行う。
  /// 履歴は送るたびに保存済みの設定を読み直し、オンのときだけ残す（ASK-08）。
  /// 機密入力の判定は、判定のたびに保存済みの除外アプリを読む（7章, AC-12）
  private static func makeAsk(
    arbiter: PanelFeatureArbiter, settingsStore: AppSettingsStore, apiKeyStore: any APIKeyStore,
    database: @escaping @MainActor () async throws -> UtterDatabase,
    usage: any UsageEventRecording, preview: InsertionPreviewPanel,
    historyGate: InputHistoryRemovalGate, translation: TranslationController,
    openSettings: @escaping @MainActor (PanelSettingsDestination) -> Void
  ) -> AskController {
    let target = AccessibilityInsertionTarget()
    let insertionTarget = AccessibilityInsertionTarget()
    let panel = AskPanel()
    let coordinator = AskCoordinator(
      inspector: target, insertionTarget: insertionTarget, field: target,
      permissions: SystemInsertionPermissions(), clock: ContinuousInsertionClock(),
      presenter: panel,
      sender: AskRequestPipeline(
        settingsStore: settingsStore, apiKeyStore: apiKeyStore, database: database, usage: usage),
      history: AskHistoryAccessor(
        settings: { AppSettingsStore(defaults: .standard).load() }, database: database,
        removalGate: historyGate),
      appNaming: WorkspaceAskAppNaming(), clipboard: PasteboardAskClipboard(),
      inserter: SystemAskInserter(
        target: insertionTarget, preview: preview, sensitivePolicy: savedSensitivePolicy),
      sensitivePolicy: savedSensitivePolicy,
      translationAvailability: { askTranslationAvailability(settingsStore: settingsStore) })
    let controller = AskController(coordinator: coordinator, arbiter: arbiter, presenter: panel)
    // 聞くパネルを閉じて調停を終えてから、添えた選択で翻訳を始める（ASK-09, #447）
    coordinator.onTranslate = { [weak translation] in translation?.begin(handoff: $0) }
    panel.onClose = { [weak coordinator] in coordinator?.close() }
    panel.onEscape = { [weak coordinator] in coordinator?.escape() }
    panel.actions = AskPanelActions(
      ask: { [weak coordinator] in coordinator?.ask($0) ?? false },
      askQuick: { [weak coordinator] in _ = coordinator?.ask($0) },
      attachSelection: { [weak coordinator] in coordinator?.attachSelection() },
      attachClipboard: { [weak coordinator] in coordinator?.attachClipboard() },
      removeAttachment: { [weak coordinator] in coordinator?.removeAttachment($0) },
      translateSelection: { [weak coordinator] in coordinator?.translateSelection() },
      retry: { [weak coordinator] in coordinator?.retry() },
      stop: { [weak coordinator] in coordinator?.stop() },
      copy: { [weak coordinator] in
        if coordinator?.copyAnswer(at: $0) != true { NSSound.beep() }
      },
      insert: { [weak coordinator] index in
        guard let coordinator else { return }
        Task { await coordinator.insertAnswer(at: index) }
      },
      openHistory: { [weak coordinator] in coordinator?.openHistory() },
      searchHistory: { [weak coordinator] in coordinator?.searchHistory($0) },
      closeHistory: { [weak coordinator] in coordinator?.closeHistory() },
      reopen: { [weak coordinator] in coordinator?.reopen($0) },
      removeHistory: { [weak coordinator] id in
        guard let coordinator else { return }
        Task { await coordinator.removeHistory(id) }
      },
      openSettings: { [weak coordinator] destination in
        // 設定の画面に移るため、パネルを閉じて録音の調停を終える
        coordinator?.close()
        openSettings(destination)
      },
      close: { [weak coordinator] in coordinator?.close() })
    // 設定画面から履歴を全部消したら、出している一覧を消す。アプリの終了まで同じものを使うため、登録は解除しない
    _ = NotificationCenter.default.addObserver(
      forName: .askHistoryRemovedAll, object: nil, queue: .main
    ) { [weak coordinator] _ in
      MainActor.assumeIsolated { coordinator?.historyRemovedAll() }
    }
    return controller
  }

  /// 保持期間を過ぎた質問の履歴を消す（起動時, ASK-08）。消せなくても起動は続ける（次の保存のときにも消す）
  private static func removeExpiredAskHistory(
    database: @escaping @MainActor () async throws -> UtterDatabase,
    gate: InputHistoryRemovalGate
  ) {
    Task {
      guard let opened = try? await database() else { return }
      let retention = AppSettingsStore(defaults: .standard).load().askHistoryRetention
      let store = AskHistoryStore(database: opened, removalGate: gate)
      _ = try? await Task.detached { try store.removeExpired(retention: retention, now: Date()) }
        .value
    }
  }

  /// 実行中のアプリの表示名（HUD の挿入完了に出す, REC-03）。起動していない・名前がなければ `nil`
  private static func appDisplayName(_ bundleID: String?) -> String? {
    guard let bundleID else { return nil }
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    return app?.localizedName
  }

  /// 機密入力の判定。保存済みの除外アプリを呼ぶたびに読む（7章, AC-12）
  private static func savedSensitivePolicy() -> SensitiveInputPolicy {
    let excludedApps = AppSettingsStore(defaults: .standard).load().excludedApps
    return SensitiveInputPolicy(excludedApps: Set(excludedApps))
  }

  /// アプリの終了時に端末の状態の監視をやめる（通知の登録を残さない）
  private static func stopAtTermination(_ monitoring: DeviceResourceMonitoring?) {
    guard let monitoring else { return }
    // アプリの終了まで登録したままにするため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { monitoring.stop() }
    }
  }

  /// 設定画面で保持モード（6章）が変わったら、STT Worker へ送る方針を送り直す。
  ///
  /// 設定は UserDefaults に保存されるため、その変更の通知で読み直し、方針が変わったときだけ送る
  private static func followRetentionSetting(
    _ monitoring: DeviceResourceMonitoring?, from initial: ModelRetentionPolicy?
  ) {
    guard let monitoring else { return }
    let tracker = ChangeTracker(current: initial)
    // アプリの終了まで登録したままにするため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated {
        let settings = AppSettingsStore(defaults: .standard).load()
        guard let policy = ModelRetentionPolicy.fromSettings(settings),
          tracker.replace(with: policy)
        else { return }
        monitoring.updatePolicy(policy)
      }
    }
  }

  /// 設定画面で録音の設定が変わったら、セッションとショートカットへ送り直す（REC-01, REC-02, REC-05, 2.2節, AC-14）。
  ///
  /// 保持モードと同じく UserDefaults の変更の通知で読み直し、値が変わったときだけ送る。
  /// どちらも進行中のセッションは変えず、セッションは次の開始時から、録音ショートカットは待機に戻ってから使う。
  /// 録音と Edit Mode のショートカットは、二重に登録しない順序で一緒に送る（`ShortcutAssignments`）。
  /// Edit Mode の押下は始める・止めるだけのため、Edit の途中で登録し直しても進行中の Edit は変えない
  private static func followRecordingSettings(
    session: SessionCoordinator, assignments: ShortcutAssignments, from initial: SessionSettings
  ) {
    let tracker = ChangeTracker(current: initial)
    // アプリの終了まで登録したままにするため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: nil, queue: .main
    ) { [weak session, weak assignments] _ in
      MainActor.assumeIsolated {
        guard let session, let assignments else { return }
        let settings = AppSettingsStore(defaults: .standard).load()
        let sessionSettings = Self.sessionSettings(from: settings)
        if tracker.replace(with: sessionSettings) {
          session.useSettings(sessionSettings)
        }
        assignments.update(from: settings)
      }
    }
  }

  /// Fn＋キーの許可の変化を反映する（#469）。
  /// 許可の変化を知らせる OS の通知はなく、utter はメニューバーのアプリで前面に来ることが少ないため、前面に来たときに加えて、
  /// Fn＋キーを割り当てている間だけ定期的に確かめる（割り当てていなければタイマーを止める）
  private static func followChordPermissions(_ assignments: ShortcutAssignments) {
    // アプリの終了まで登録したままにするため、戻り値（登録の解除に使う）は持たない
    _ = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak assignments] _ in
      MainActor.assumeIsolated { assignments?.refreshChordPermissions() }
    }
    let poller = RepeatingTimer(interval: chordPermissionCheckInterval) { [weak assignments] in
      assignments?.refreshChordPermissions()
    }
    assignments.onFunctionChordsChange = { poller.setRunning($0) }
    poller.setRunning(assignments.usesFunctionChords)
  }

  /// Fn＋キーの許可を確かめる間隔（仮置き。録音の権限の確認 `ShortcutCoordinator.permissionCheckInterval` と同じ）
  private static let chordPermissionCheckInterval: TimeInterval = 5

  /// セッションに使う録音・入力の設定。保存された設定から作る（`SessionSettings.fromSettings`）。
  ///
  /// Debug ビルドに限り、入力モードは起動引数が保存値より優先する:
  /// `-UtterDebugInputMode realtimePreview`（または `instant` / `realtimeDirect`）
  private static func sessionSettings(from settings: AppSettings) -> SessionSettings {
    var result = SessionSettings.fromSettings(settings)
    #if DEBUG
      switch debugArgument("UtterDebugInputMode") {
      case "realtimePreview": result.inputMode = .realtimePreview
      case "instant": result.inputMode = .instant
      case "realtimeDirect": result.inputMode = .realtimeDirect
      default: break
      }
    #endif
    return result
  }

  /// 使う STT エンジン。既定のエンジンは Phase 0 の判定（11章）待ちのため、構成で明示的に選ばない限り `nil`。
  ///
  /// Config/Local.xcconfig の `UTTER_MAC_STT_ENGINE`（Info.plist の `UtterSTTEngine`）で選ぶ。
  /// Release で受け付けるのは `speechAnalyzer` だけで、知らない値・空の値は `nil`（判定は `STTEngineSetting`）。
  /// Debug ビルドに限り、起動引数がビルド設定より優先し、開発用の `stub`（Worker の往復の確認用）も選べる:
  /// `open utter.app --args -UtterDebugSTTEngine speechAnalyzer`
  static func selectedEngine() -> STTEngineKind? {
    #if DEBUG
      let launchArgument = debugArgument("UtterDebugSTTEngine")
      let allowsStub = true
    #else
      let launchArgument: String? = nil
      let allowsStub = false
    #endif
    let value = Bundle.main.object(forInfoDictionaryKey: STTEngineSetting.infoPlistKey) as? String
    return STTEngineSetting.resolve(
      buildSetting: value, launchArgument: launchArgument, allowsStub: allowsStub)
  }

  #if DEBUG
    /// 起動引数だけを見る（defaults write で保存した値は読まない）
    private static func debugArgument(_ key: String) -> String? {
      UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[key] as? String
    }
  #endif
}

/// 直前に送った設定の値（STT Worker へ送った保持の方針、セッションへ送った録音の設定）。
/// 同じ値を送り直さないために持つ
@MainActor
private final class ChangeTracker<Value: Equatable> {
  private(set) var value: Value?

  init(current: Value?) {
    value = current
  }

  /// 値が変わったら置き換えて `true`。同じなら `false`
  func replace(with newValue: Value) -> Bool {
    guard newValue != value else { return false }
    value = newValue
    return true
  }
}
