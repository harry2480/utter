import Foundation
import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText
import UtteriOSKit

/// iOS 本体アプリの起動部（Composition Root）。
///
/// 録音（AVAudioSession / AVAudioEngine）・音声認識・ローカル整形・共有結果の保存を組み立てる。
/// - 音声認識は iOS の STT エンジンの判定（#54）まで `UnconfiguredSpeechRecognizer`（録音のみ・認識しない）。
///   Config/Local.xcconfig の `UTTER_IOS_STT_ENGINE`（Debug は起動引数 `-UtterSpeechEngine`）で `speechAnalyzer` を
///   明示したときだけ SpeechAnalyzer を使い、そのモデルは設定画面の操作でだけ取得する（PERM-03）
/// - 整形は Local Basic。文体（Raw / Natural / Structured）はホームで選び、`AppSettingsStore` に保存する。
///   処理系にクラウド AI を選び、Claude への送信に同意し、API キー（本体アプリの Keychain）と月次予算・単価表がそろったときだけ
///   Claude で整形する（iOS-10）。同意・設定は `UserDefaults.standard`（App Group ではない）に保存する
/// - 共有結果と本体アプリの状態（キーボード拡張の案内用, iAC-07）は、App Group（Config/Local.xcconfig）を設定したときだけ
///   App Group に書く（#56）
/// - セットアップ画面（#200）は、App Group を設定したときだけキーボード拡張からの報告を読む。個人署名の期限は
///   `embedded.mobileprovision` から読み、読めなければ出さない
/// - 入力履歴（iOS-HIST-01〜03・05）は既定でオフ。オンにしたときだけ、Application Support の専用のデータベースのファイル
///   （推定費用・統計のデータベースとは別。App Group には置かない）に保存する。「閉じても録音を続ける」の結果は、
///   キーボードが App Group に書く「入れた結果のセッションIDの控え」を読んでから保存する
@main
struct UtterApp: App {
  @State private var model: RecordingSessionModel
  @State private var home: HomeSettingsModel
  @State private var refinementSettings: RefinementSettingsModel
  @State private var consentSettings: ConsentSettingsModel
  @State private var claudeAPIKeySettings: APIKeySettingsModel
  @State private var speechModel: SpeechModelSettingsModel?
  @State private var setup: SetupChecklistModel
  /// キーボードの「アプリで直す」から開かれたときに直す結果（iOS-05）
  @State private var editingResult: EditingResult?
  /// 直した結果を、元のアプリに戻ったキーボードに自動で入れてもらう要求の書き込み先（App Group を使えるときだけ）
  private let editedInsertStore: StandbySessionStore?
  private let signingExpiry: SigningExpiry?
  private let speechEngine: SpeechEngineSelection
  private let hostAppStatus: HostAppStatusPublisher?
  private let signals: RecordingSignalObserver
  /// 待機セッション。App Group を設定したときだけ（キーボードとやりとりする場所が要る, #56）
  private let standby: StandbyDriver?
  /// 入力履歴（iOS-HIST-01〜03・05）。記録と画面で同じものを使う
  private let history: MainAppInputHistory
  /// 設定の「使用量」の統計（AI-08, #297）
  private let usageStatistics: UsageStatisticsModel
  /// 使用量の、音声入力の文字数の推移と過去30日の合計（AI-08, #298）
  private let dailyCharacterCounts: DailyCharacterCountsModel
  /// 辞書（TXT-03, #298）。辞書のタブと録音の整形で同じデータベースを使う
  private let dictionary: DictionaryScreenModel
  /// キーボードの文字入力の設定（iOS-IME-04・07, #283）。キーボードと結果を共有しているときだけ App Group に書く
  private let keyboardInput: KeyboardInputSettingsModel
  private let keyboardCustomization: KeyboardCustomizationModel
  /// 翻訳のタブ（iTRN-01〜07）
  private let translation: TranslationScreenModel
  /// 画像を翻訳（iTRN-11）の文字認識の準備。起動時と、翻訳のタブを開いたときに使う
  private let imageTextPreparation: TranslationImageTextPreparation
  /// 共有から翻訳（iTRN-15）の受け渡し。App Group を設定したときだけ
  private let translationShare: TranslationShareHandoffStore?

  init() {
    let speechEngine = Self.speechEngine()
    // 設定画面と本体アプリの状態の書き込みで同じものを使う
    let modelAssets = speechEngine.makeModelAssets()
    let appGroupIdentifier =
      Bundle.main.object(forInfoDictionaryKey: "UtterAppGroupIdentifier") as? String
    let storage = SharedResultStorage.resolve(
      appGroupIdentifier: appGroupIdentifier, appLocalDirectory: Self.appLocalResultsDirectory())
    // 整形と予算・同意の画面とクラウド整形で同じ保存先を使い、変更・撤回を次の送信から反映する（AC-06）
    let settingsStore = AppSettingsStore(defaults: .standard)
    // 整形は Claude に限る（iOS-10）。以前に端末内の整形（Local Basic）を選んでいた設定は Claude に切り替える
    var savedSettings = settingsStore.load()
    if savedSettings.refinementEngine != .cloudAI {
      savedSettings.refinementEngine = .cloudAI
      try? settingsStore.save(savedSettings)
    }
    let claudeAPIKeyStore = KeychainAPIKeyStore.claude()
    // 予算の記録・推定費用の表示・統計の記録で同じ接続を使う（同じファイルを別の接続で開かない）
    let database = SharedDatabaseOpener(url: Self.databaseURL())
    // 使用量と費用の統計（AI-08）。整形・書き換えの送信と、結果を保存した音声入力で同じ口に記録する。
    // 日・月の区切りは予算と同じ暦（グレゴリオ暦・端末のタイムゾーン）。統計の画面の集計にも同じ暦を使う
    let statisticsCalendar = Calendar(identifier: .gregorian)
    let usage = UsageEventRecorder(
      isEnabled: { AppSettingsStore(defaults: .standard).load().usageStatisticsEnabled },
      database: { try database.database() }, calendar: statisticsCalendar)
    usageStatistics = UsageStatisticsModel.standard(
      database: { try database.database() }, calendar: statisticsCalendar)
    dailyCharacterCounts = DailyCharacterCountsModel.standard(
      database: { try database.database() }, calendar: statisticsCalendar)
    // 13 か月より古い統計を起動時に消す（記録の前にも消す）
    usage.removeExpired()
    // 整形と声で直す書き換えで、同じ予算の記録先を使う（推定費用を同じ累計に足す）
    // データベースは最初のクラウド整形のときに、メインスレッドの外で開く
    let budgetSource = UsageStoreBudgetSource(
      makeStore: { MonthlyUsageStore(database: try database.database()) },
      pendingReservationURL: URL.applicationSupportDirectory.appending(
        path: "PendingCloudRefinementCost.json"))
    let cloudRefinement = CloudRefinement(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, budgetSource: budgetSource,
      // Claude で整形できなければ、端末内の整形の結果を入れずに失敗として知らせる
      requiresCloud: true, usage: usage)
    // 挿入前の結果を声で直す（iOS-04）。整形と同じ同意・API キー・予算で送る
    let cloudRevision = CloudRevision(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, budgetSource: budgetSource,
      usage: usage)
    // Compose（iOS-11）。整形とは別の同意で送り、同じ API キー・予算の記録先・統計の記録の口を使う
    let cloudCompose = CloudCompose(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, budgetSource: budgetSource,
      usage: usage)
    // 翻訳のタブ（iTRN-02）。整形・Compose とは別の同意で送り、同じ API キー・予算の記録先・統計の記録の口を使う
    let cloudTranslation = CloudTranslation(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore, budgetSource: budgetSource,
      usage: usage)
    let historyDatabase = InputHistoryDatabaseOpener(directory: Self.historyDirectory())
    translationShare = appGroupIdentifier.flatMap {
      TranslationShareHandoffStore(groupIdentifier: $0)
    }
    let translationHistory = MainAppTranslationHistory(
      settings: { AppSettingsStore(defaults: .standard).load() },
      database: { try historyDatabase.database() })
    // 保持期間を過ぎた翻訳の履歴を起動時に消す（保存のときにも消す, iTRN-14）
    Task { await translationHistory.removeExpired() }
    // 画像を翻訳（iTRN-11）の文字認識を裏で準備する（起動時は、アプリか OS が替わった後の最初の起動だけ）
    let imageTextPreparation = TranslationImageTextPreparation(reader: VisionImageTextReader())
    self.imageTextPreparation = imageTextPreparation
    Task(priority: .utility) { await imageTextPreparation.prepareAtLaunch() }
    translation = TranslationScreenModel(
      sender: cloudTranslation, detector: NaturalLanguageDetector(),
      // 送る文脈は辞書語だけ（iTRN-03 / CTX-03）。送るたびにメインスレッドの外で読む
      dictionaryTerms: {
        await Task.detached { (try? DictionaryStore(database: database.database()).terms()) ?? [] }
          .value
      },
      copy: { text in Task { await PasteboardCopier().copy(text) } },
      // 画像を翻訳（iTRN-11）。画像の中の文字は端末の中で読み、画像は送らない
      imageReader: VisionImageTextReader(),
      // 翻訳の履歴（iTRN-14）。入力履歴と同じ本体アプリの中のデータベースに置き、App Group には置かない
      history: translationHistory)
    // 入力履歴。履歴のデータベースは推定費用・統計とは別のファイルで、記録と画面で同じ接続を使う（iOS-HIST-05）。
    // 控え（入れた結果のセッションID）は、キーボードと結果を共有しているときだけ読む
    let appGroupForHistory =
      storage.sharing == .appGroup
      ? appGroupIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
    let history = MainAppInputHistory(
      settingsStore: settingsStore,
      // 書き込みの中で最新の設定を読む（UserDefaults の読み取りはスレッドを問わない）
      loadSettings: { AppSettingsStore(defaults: .standard).load() },
      database: { try historyDatabase.database() }, sharedResults: storage.store,
      receipts: appGroupForHistory.isEmpty
        ? nil : SharedResultInsertionReceiptStore(groupIdentifier: appGroupForHistory),
      // キーボードに出す最近の履歴（iOS-HIST-04）。キーボードと結果を共有しているときだけ書く
      keyboardHistory: appGroupForHistory.isEmpty
        ? nil
        : KeyboardRecentHistoryStore(groupIdentifier: appGroupForHistory).map { store in
          KeyboardRecentHistoryPublisher(
            loadSettings: { AppSettingsStore(defaults: .standard).load() },
            database: { try historyDatabase.database() }, store: store)
        })
    self.history = history
    keyboardInput = KeyboardInputSettingsModel(
      store: appGroupForHistory.isEmpty
        ? nil : KeyboardInputSettingsStore(groupIdentifier: appGroupForHistory))
    keyboardCustomization = KeyboardCustomizationModel(
      store: appGroupForHistory.isEmpty
        ? nil : KeyboardCustomizationStore(groupIdentifier: appGroupForHistory))
    // 辞書の読みのある語を、キーボードの変換の候補に渡す（iOS-IME-05, #285）。読み込むたびに App Group に書き出す
    let dictionary = DictionaryScreenModel(
      database: { try database.database() },
      keyboardDictionary: appGroupForHistory.isEmpty
        ? nil : KeyboardUserDictionaryStore(groupIdentifier: appGroupForHistory))
    self.dictionary = dictionary
    // 起動時にも書き出す（辞書の画面を開かなくても、更新前に足した語をキーボードに渡す）。書き出し先がなければ読まない
    if !appGroupForHistory.isEmpty {
      Task { await dictionary.load() }
    }
    // 起動時に保存期間を過ぎた履歴を消す（オフならデータベースを開かない）
    Task { await history.removeExpired() }
    // ホームで選んだ文体（整形モード）は同じ保存先に書き、次の録音から使う
    let home = HomeSettingsModel(store: settingsStore)
    // 待機セッションがオーディオセッションを保っている間は、録音がカテゴリを変えず、セッションを手放さない
    let standbyAudio = StandbyAudioSessionAdapter()
    let model = RecordingSessionModel(
      recorder: AudioEngineRecorder(
        requestsSpeechRecognitionPermission: speechEngine.requestsSpeechRecognitionPermission,
        holdsSession: { standbyAudio.isHolding }),
      recognizer: Self.makeRecognizer(speechEngine),
      // 整形と予算の画面で保存した記号の名前の設定（TXT-05, #289）を、整形のたびに読む
      spokenSymbols: {
        let settings = settingsStore.load()
        return SpokenSymbolSettings(
          isEnabled: settings.spokenSymbolConversionEnabled,
          disabledSymbolNames: settings.disabledSpokenSymbols)
      },
      // 辞書の置換・辞書語（TXT-03, #298）。整形のたびにメインスレッドの外で読む
      dictionary: {
        await Task.detached { DictionaryScreenModel.load(database: { try database.database() }) }
          .value
      },
      // カスタム指示（#298）。整形のたびに読む
      customInstruction: { settingsStore.load().customInstruction },
      cloudRefinement: cloudRefinement,
      cloudRevision: cloudRevision, cloudCompose: cloudCompose,
      refinementMode: home.style, storage: storage, copier: PasteboardCopier(),
      // 結果に期限を設けない。挿入するか消すまで残す（利用者の判断, iOS-IPC-02 の例外）
      resultConfiguration: .withoutExpiry, usage: usage, history: history)
    // 録音中の途中の文字も Claude で整形して見せる（表示のためだけ。送る条件は止めた後の整形と同じ）
    model.refinesLiveTranscript = true
    _model = State(initialValue: model)
    _home = State(initialValue: home)
    _speechModel = State(
      initialValue: modelAssets.map { SpeechModelSettingsModel(assets: $0) })
    self.speechEngine = speechEngine
    _refinementSettings = State(
      initialValue: RefinementSettingsModel(
        store: settingsStore,
        // 推定費用の表示のときに、メインスレッドの外で開く
        openUsageStore: { MonthlyUsageStore(database: try database.database()) },
        // 統計を消しても、予算の判定に使う月の合計（monthlyUsage）は消さない（AI-08）
        removeUsageStatistics: { await usage.removeAll() }))
    _consentSettings = State(
      initialValue: ConsentSettingsModel(
        controller: ConsentSettingsController(
          store: settingsStore, additionalScopes: ConsentScreenState.iOSScopes)))
    _claudeAPIKeySettings = State(initialValue: APIKeySettingsModel(store: claudeAPIKeyStore))
    hostAppStatus = HostAppStatusPublisher.resolve(
      appGroupIdentifier: appGroupIdentifier, permissions: SystemHostAppPermissionReader(),
      speechEngine: speechEngine, speechModel: modelAssets,
      settingsStore: settingsStore, composeAPIKeyStore: claudeAPIKeyStore)
    signals = RecordingSignalObserver(model: model)
    // キーボード拡張からの報告は、共有結果と同じ App Group を開けたときだけ読む（#56）
    let sharesWithKeyboard = storage.sharing == .appGroup
    let appGroupID = appGroupIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let setupReportStore =
      sharesWithKeyboard ? KeyboardSetupReportStore(groupIdentifier: appGroupID) : nil
    editedInsertStore =
      sharesWithKeyboard ? StandbySessionStore(groupIdentifier: appGroupID) : nil
    standby = Self.makeStandby(
      model: model, audio: standbyAudio, appGroupID: sharesWithKeyboard ? appGroupID : nil,
      history: history,
      composeAvailability: {
        CloudCompose.availability(settings: settingsStore.load(), apiKeyStore: claudeAPIKeyStore)
      })
    _setup = State(
      initialValue: SetupChecklistModel(
        store: SetupMarksStore(defaults: .standard), reportReader: setupReportStore,
        sharesWithKeyboard: sharesWithKeyboard, microphone: SystemMicrophonePermission()))
    signingExpiry = Self.signingExpiry()
  }

  var body: some Scene {
    WindowGroup {
      MainTabView(
        model: model, home: home, refinementSettings: refinementSettings,
        consentSettings: consentSettings,
        claudeAPIKeySettings: claudeAPIKeySettings, speechEngine: speechEngine,
        speechModel: speechModel, hostAppStatus: hostAppStatus, standby: standby, setup: setup,
        signingExpiry: signingExpiry, history: history, usageStatistics: usageStatistics,
        dailyCharacterCounts: dailyCharacterCounts, dictionary: dictionary,
        keyboardInput: keyboardInput, keyboardCustomization: keyboardCustomization,
        translation: translation, imageTextPreparation: imageTextPreparation,
        translationShare: translationShare
      )
      .onOpenURL { url in openedByURL(url) }
      .sheet(item: $editingResult) { editing in
        ResultEditView(
          model: model, sessionID: editing.sessionID,
          insertsOnReturn: editedInsertStore != nil
        ) { replacement in
          // 元のアプリに戻ってキーボードが出たら、直した結果を自動で入れてもらう。
          // 直す前の結果がすでに入っている・入れている・確かめる必要があるときは、同じ発話を2回入れないよう
          // 要求を書かず、キーボードの確かめる画面から入れてもらう
          guard let editedInsertStore, replacement.allowsAutomaticInsertion else { return false }
          do {
            try await editedInsertStore.saveEditedInsertRequest(
              EditedResultInsertRequest(sessionID: replacement.sessionID, at: Date()))
            return true
          } catch {
            return false
          }
        }
      }
    }
  }

  /// キーボードから開かれたときの処理。それ以外の URL では開くだけで何もしない。
  /// - マイクから開かれたら、待機を始める（iOS-03・iOS-04, #267）。キーボードが書いた要求があり、本体アプリで録音中・
  ///   録音の準備中でなければ始める
  /// - 「手で直す」から開かれたら、その結果を直す画面を出す（iOS-05）。挿入を待っている結果でなければ画面で知らせる
  private func openedByURL(_ url: URL) {
    let scheme = Bundle.main.object(forInfoDictionaryKey: "UtterHostAppURLScheme") as? String
    switch HostAppLaunchRequest(url: url, scheme: scheme) {
    case .startStandby(let requestID):
      guard let standby else { return }
      let model = model
      Task {
        await standby.startRequestedByKeyboard(requestID: requestID) { model.canStartStandby }
      }
    case .editResult(let sessionID):
      editingResult = EditingResult(sessionID: sessionID)
    case .translateShared(let handoffID):
      // 共有拡張が置いた受け渡しを1回だけ読み、翻訳のタブの入力欄に入れる（自動では送らない, iTRN-15）
      if let handoff = translationShare?.take(handoffID, now: Date()) {
        let translation = translation
        Task { await translation.receiveShared(handoff) }
      }
    case nil:
      return
    }
  }

  /// 待機セッションを組み立てる。App Group を使えないときは `nil`
  private static func makeStandby(
    model: RecordingSessionModel, audio: StandbyAudioSessionAdapter, appGroupID: String?,
    history: MainAppInputHistory,
    composeAvailability: @escaping @MainActor () -> ComposeAvailability
  ) -> StandbyDriver? {
    guard let appGroupID, !appGroupID.isEmpty,
      let store = StandbySessionStore(groupIdentifier: appGroupID)
    else {
      return nil
    }
    let preferences = StandbyPreferences()
    let coordinator = StandbySessionCoordinator(
      signals: NotifyingStandbySignals(store: store, groupIdentifier: appGroupID),
      audio: audio,
      capture: RecordingStandbyCapture(
        model: model, liveWriter: store,
        streamsDictation: { preferences.insertionMode == .streaming }),
      configuration: preferences.sessionConfiguration,
      insertionMode: { preferences.insertionMode }, composeAvailability: composeAvailability)
    return StandbyDriver(
      coordinator: coordinator, audio: audio, preferences: preferences, groupIdentifier: appGroupID,
      store: store, history: history)
  }

  /// アプリに埋め込まれたプロビジョニングプロファイルから個人署名の期限を読む（12.6節）。
  /// App Store・TestFlight のビルドやシミュレータにはないため、読めなければ `nil`
  private static func signingExpiry() -> SigningExpiry? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Data(contentsOf: url)
    else {
      return nil
    }
    return SigningExpiry(mobileProvision: data)
  }

  /// App Group を使わないときの共有結果の保存先。端末のバックアップに本文を含めない
  private static func appLocalResultsDirectory() -> URL {
    var directory = URL.applicationSupportDirectory.appending(
      path: "SharedResults", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? directory.setResourceValues(values)
    return directory
  }

  /// 入力履歴のデータベースを置くディレクトリ（iOS-HIST-05）。アプリ内にだけ置き、キーボードとは共有しない。
  /// バックアップから外し、最初のロック解除までの保護をかけるのは `InputHistoryDatabaseOpener`
  private static func historyDirectory() -> URL {
    URL.applicationSupportDirectory.appending(path: "InputHistory", directoryHint: .isDirectory)
  }

  /// 使用量（推定費用の累計）と使用量と費用の統計のデータベース。アプリ内にだけ置き、キーボードとは共有しない
  private static func databaseURL() -> URL {
    URL.applicationSupportDirectory.appending(path: "utter.sqlite")
  }

  /// STT エンジンの選択。既定は未設定（#54 の判定待ち）
  private static func speechEngine() -> SpeechEngineSelection {
    var launchArgument: String?
    #if DEBUG
      // 開発中に実機で試すため、起動引数 -UtterSpeechEngine speechAnalyzer でビルド設定を上書きできる
      launchArgument = UserDefaults.standard.string(forKey: "UtterSpeechEngine")
    #endif
    return SpeechEngineSelection.resolve(
      buildSetting: Bundle.main.object(forInfoDictionaryKey: "UtterSpeechEngine") as? String,
      launchArgument: launchArgument)
  }

  private static func makeRecognizer(_ engine: SpeechEngineSelection) -> any SpeechRecognizer {
    #if DEBUG
      // 開発中に保存・コピーの流れを確かめるため、起動引数 -UtterStubSpeechRecognizer YES で固定の結果を返す
      if UserDefaults.standard.bool(forKey: "UtterStubSpeechRecognizer") {
        return StubSpeechRecognizer(steps: [.confirmed("これはテスト用の認識結果です")])
      }
    #endif
    return engine.makeRecognizer()
  }
}
