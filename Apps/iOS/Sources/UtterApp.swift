import Foundation
import SwiftUI
import UtterAI
import UtterPersistence
import UtterSpeech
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
@main
struct UtterApp: App {
  @State private var model: RecordingSessionModel
  @State private var home: HomeSettingsModel
  @State private var refinementSettings: RefinementSettingsModel
  @State private var consentSettings: ConsentSettingsModel
  @State private var claudeAPIKeySettings: APIKeySettingsModel
  @State private var speechModel: SpeechModelSettingsModel?
  @State private var setup: SetupChecklistModel
  private let signingExpiry: SigningExpiry?
  private let speechEngine: SpeechEngineSelection
  private let hostAppStatus: HostAppStatusPublisher?
  private let signals: RecordingSignalObserver
  /// 待機セッション。App Group を設定したときだけ（キーボードとやりとりする場所が要る, #56）
  private let standby: StandbyDriver?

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
    let databaseURL = Self.databaseURL()
    let cloudRefinement = CloudRefinement(
      settingsStore: settingsStore, apiKeyStore: claudeAPIKeyStore,
      // データベースは最初のクラウド整形のときに、メインスレッドの外で開く
      budgetSource: UsageStoreBudgetSource(
        makeStore: { MonthlyUsageStore(database: try UtterDatabase.open(at: databaseURL)) },
        pendingReservationURL: URL.applicationSupportDirectory.appending(
          path: "PendingCloudRefinementCost.json")),
      // Claude で整形できなければ、端末内の整形の結果を入れずに失敗として知らせる
      requiresCloud: true)
    // ホームで選んだ文体（整形モード）は同じ保存先に書き、次の録音から使う
    let home = HomeSettingsModel(store: settingsStore, speechEngine: speechEngine)
    // 待機セッションがオーディオセッションを保っている間は、録音がカテゴリを変えず、セッションを手放さない
    let standbyAudio = StandbyAudioSessionAdapter()
    let model = RecordingSessionModel(
      recorder: AudioEngineRecorder(
        requestsSpeechRecognitionPermission: speechEngine.requestsSpeechRecognitionPermission,
        holdsSession: { standbyAudio.isHolding }),
      recognizer: Self.makeRecognizer(speechEngine), cloudRefinement: cloudRefinement,
      refinementMode: home.style, storage: storage, copier: PasteboardCopier())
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
        openUsageStore: { MonthlyUsageStore(database: try UtterDatabase.open(at: databaseURL)) }))
    _consentSettings = State(
      initialValue: ConsentSettingsModel(
        controller: ConsentSettingsController(store: settingsStore)))
    _claudeAPIKeySettings = State(initialValue: APIKeySettingsModel(store: claudeAPIKeyStore))
    hostAppStatus = HostAppStatusPublisher.resolve(
      appGroupIdentifier: appGroupIdentifier, permissions: SystemHostAppPermissionReader(),
      speechEngine: speechEngine, speechModel: modelAssets,
      settingsStore: settingsStore)
    signals = RecordingSignalObserver(model: model)
    // キーボード拡張からの報告は、共有結果と同じ App Group を開けたときだけ読む（#56）
    let sharesWithKeyboard = storage.sharing == .appGroup
    let appGroupID = appGroupIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let setupReportStore =
      sharesWithKeyboard ? KeyboardSetupReportStore(groupIdentifier: appGroupID) : nil
    standby = Self.makeStandby(
      model: model, audio: standbyAudio, appGroupID: sharesWithKeyboard ? appGroupID : nil)
    _setup = State(
      initialValue: SetupChecklistModel(
        store: SetupMarksStore(defaults: .standard), reportReader: setupReportStore,
        sharesWithKeyboard: sharesWithKeyboard, microphone: SystemMicrophonePermission()))
    signingExpiry = Self.signingExpiry()
  }

  var body: some Scene {
    WindowGroup {
      RecordingView(
        model: model, home: home, refinementSettings: refinementSettings,
        consentSettings: consentSettings,
        claudeAPIKeySettings: claudeAPIKeySettings, speechEngine: speechEngine,
        speechModel: speechModel, hostAppStatus: hostAppStatus, standby: standby, setup: setup,
        signingExpiry: signingExpiry
      )
      .onOpenURL { url in openedByURL(url) }
    }
  }

  /// キーボードのマイクから開かれたら、待機を始める（iOS-03・iOS-04, #267）。
  /// キーボードが書いた要求があり、本体アプリで録音中・録音の準備中でなければ始める。それ以外の URL では開くだけで何もしない
  private func openedByURL(_ url: URL) {
    let scheme = Bundle.main.object(forInfoDictionaryKey: "UtterHostAppURLScheme") as? String
    guard case .startStandby(let requestID) = HostAppLaunchRequest(url: url, scheme: scheme),
      let standby
    else {
      return
    }
    let model = model
    Task { await standby.startRequestedByKeyboard(requestID: requestID) { model.canStartStandby } }
  }

  /// 待機セッションを組み立てる。App Group を使えないときは `nil`
  private static func makeStandby(
    model: RecordingSessionModel, audio: StandbyAudioSessionAdapter, appGroupID: String?
  ) -> StandbyDriver? {
    guard let appGroupID, !appGroupID.isEmpty,
      let store = StandbySessionStore(groupIdentifier: appGroupID)
    else {
      return nil
    }
    let preferences = StandbyPreferences()
    let coordinator = StandbySessionCoordinator(
      signals: NotifyingStandbySignals(store: store, groupIdentifier: appGroupID),
      audio: audio, capture: RecordingStandbyCapture(model: model, liveWriter: store),
      configuration: preferences.sessionConfiguration,
      insertionMode: { preferences.insertionMode })
    return StandbyDriver(
      coordinator: coordinator, audio: audio, preferences: preferences, groupIdentifier: appGroupID,
      store: store)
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

  /// 辞書・使用量（推定費用の累計）のデータベース。アプリ内にだけ置き、キーボードとは共有しない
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
