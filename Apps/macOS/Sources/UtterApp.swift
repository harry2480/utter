import SwiftUI
import UtterAI
import UtterPersistence

/// macOS アプリの起動部（Composition Root）。
///
/// メニューバーに常駐し、Dock には出さない（Info.plist の `LSUIElement`）。本体ウィンドウを開いている間だけ出す（#326）。
/// 部品の組み立ては `AppComposition`、セッションの進行は `SessionCoordinator` が持つ。
/// 整形（`SessionRefinementPipeline`）は API キーの画面と同じ `claudeAPIKeyStore`、入力履歴の画面と同じ `database` を使う（AC-12）。
/// クラウド STT（`CloudSpeechRecognitionPipeline`, #188）と、整形の OpenAI API キー方式（#58）は、
/// API キーの画面と同じ `openAIAPIKeyStore` を使う。
/// Sign in with ChatGPT（#50）は、整形と設定画面で同じ `chatGPTAccount` を使う（トークンの更新を1か所で直列にするため）。
///
/// 機能ごとの画面（`Scene`）とメニューの項目は、機能のディレクトリ（`Sources/<機能>/`）に置き、
/// ここと `AppMenu` には1機能1行で並べるだけにする。複数の PR が同じ行を書き換えないようにするため。
/// アプリ全体で1つずつ持つ部品（`AppComposition`）は、ここで持って `.environment` で渡す。
@main
struct UtterApp: App {
  private static let claudeAPIKeyStore = KeychainAPIKeyStore.claude()
  private static let openAIAPIKeyStore = KeychainAPIKeyStore.openAI()
  /// Sign in with ChatGPT のアカウント。作るだけでは Keychain もネットワークも使わない
  private static let chatGPTAccount = ChatGPTAccountSession(
    store: KeychainChatGPTAccountStore.standard())
  /// アプリが使う SQLite データベース。辞書・使用量・入力履歴で1つを共有する
  private static let database = AppDatabaseProvider()
  /// 質問の履歴の全削除の世代（ASK-08）。聞くの保存と設定画面の「履歴を消す」で同じものを使い、
  /// 消す前に始めた保存が後から書き込まれないようにする
  private static let askHistoryGate = InputHistoryRemovalGate()
  /// 翻訳の履歴の全削除の世代（TRN-12）。翻訳の保存と設定画面の「履歴を消す」で同じものを使う
  private static let translationHistoryGate = InputHistoryRemovalGate()
  /// 使用量と費用の統計の記録の口（AI-08）。送信・音声入力の記録と「統計を消す」で同じ待ち行列を使い、順序を入れ替えない
  private static let usage = UsageEventRecorder.standard(database: database, calendar: calendar)
  /// 統計の日の区切りに使う暦。記録（`usage`）とホームの集計（#313）で同じ値を使う。
  /// 保存する日（`UsageDate`）は元号を持たないため、端末の暦の設定（和暦など）によらずグレゴリオ暦にし、タイムゾーンは端末に合わせる
  /// （`autoupdatingCurrent`。起動中にタイムゾーンを変えても、次の記録・集計から変えた後の日付で区切る）
  private static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .autoupdatingCurrent
    return calendar
  }()
  /// 設定画面で選んでいるタブ。本体ウィンドウの文体の画面から「アプリ別」を開くときに使う（#316）
  private static let settingsNavigation = SettingsNavigation()
  /// 本体ウィンドウで選んでいる画面。メニューの「設定…」と ⌘, で「設定」を出すときにも使う（#325）
  private static let mainWindowNavigation = MainWindowNavigation()
  /// 本体ウィンドウを開いている間だけ Dock と ⌘Tab に出す（#326）
  private static let mainWindowActivation = MainWindowActivation()
  /// 設定の保存先。同意の画面と、整形・Edit Mode の送信（`AppComposition`）で同じものを使う。
  /// 同意の写し（`AppSettingsStore.consentMirror`）は保存先ごとに持つため、別に作った保存先での撤回は送信側に届かない（#347）
  private static let settingsStore = AppSettingsStore(defaults: .standard)

  /// ペットの育成の記録（PET-05）。音声入力の記録とペット画面・「育成の記録を消す」で同じものを使い、順序を入れ替えない
  private static let petGrowth = PetGrowthModel.standard(
    settingsStore: settingsStore, database: database, calendar: calendar)

  @State private var composition = AppComposition(
    claudeAPIKeyStore: Self.claudeAPIKeyStore, openAIAPIKeyStore: Self.openAIAPIKeyStore,
    chatGPTAccount: Self.chatGPTAccount, database: Self.database, usage: Self.usage,
    settingsStore: Self.settingsStore, askHistoryGate: Self.askHistoryGate,
    translationHistoryGate: Self.translationHistoryGate, petGrowth: Self.petGrowth)
  /// メニューの状態と切り替え（#197）。設定画面と同じ保存先（UserDefaults の設定）を使う
  @State private var menuBar = MenuBarModel.standard()
  /// 設定画面の状態一式。本体ウィンドウの「設定」（#324）に出す。
  /// STT エンジンは `composition.sttEngine` と同じ `AppComposition.selectedEngine()` で決める（ビルド設定から決まり、起動中は変わらない）
  @State private var settings = SettingsModels(
    consentStore: Self.settingsStore,
    claudeAPIKeyStore: Self.claudeAPIKeyStore, openAIAPIKeyStore: Self.openAIAPIKeyStore,
    chatGPTAccount: Self.chatGPTAccount, database: Self.database, usage: Self.usage,
    sttEngine: AppComposition.selectedEngine(), navigation: Self.settingsNavigation,
    calendar: Self.calendar, askHistoryGate: Self.askHistoryGate,
    translationHistoryGate: Self.translationHistoryGate)
  /// 辞書の編集の状態。本体ウィンドウの辞書画面（#314）に出す
  @State private var dictionary = DictionaryEditorModel.standard(database: Self.database)
  /// ホームの文字数の読み込み。本体ウィンドウのホーム（#313）に出す
  @State private var home = HomeScreenModel.standard(
    database: Self.database, calendar: Self.calendar)
  /// ホームの最近の入力の読み込み（#328）。入力履歴のウインドウと同じデータベースを読む
  private static let recentInputs: HomeRecentInputsModel = .standard(
    database: database, calendar: calendar,
    removeEntry: { await inputHistory.remove(session: $0) })
  /// 入力履歴のウインドウの状態。ホームの最近の入力の削除もここを通す。
  /// 有効化・無効化・削除したら、ホームの最近の入力を読み直す（開いていなければ何もしない, #328）
  private static let inputHistory: InputHistoryModelProvider = InputHistoryModelProvider(
    database: database, settingsStore: AppSettingsStore(defaults: .standard),
    onHistoryChanged: { Task { await recentInputs.reload() } })
  /// 自動更新。appcast URL と公開鍵がビルド設定で与えられていなければ Sparkle を起動しない（既定無効）。
  @State private var updater = SoftwareUpdater(infoDictionary: Bundle.main.infoDictionary ?? [:])

  var body: some Scene {
    MenuBarExtra {
      AppMenu()
        .environment(composition)
        // 録音ショートカットの登録（`AppComposition` が持つ）。メニューの表示に使う
        .environment(composition.shortcuts)
        .environment(menuBar)
        .environment(updater)
        // メニューの「設定…」で本体ウィンドウの「設定」を出す（#325）
        .environment(Self.mainWindowNavigation)
        .environment(settings.navigation)
    } label: {
      // 録音中だけアイコンを変える（#307）
      MenuBarIcon(session: composition.session)
        // 翻訳パネルから設定を開けるようにする（#441）
        .modifier(
          PanelSettingsOpenerConnection(
            opener: composition.settingsOpener, navigation: Self.mainWindowNavigation,
            settingsNavigation: settings.navigation, settingsModel: settings.model,
            usageStatistics: settings.usageStatistics))
    }
    .menuBarExtraStyle(.window)
    // 機能ごとの画面。1機能1行で、関係する機能の近くに足す
    MainWindowScene(
      navigation: Self.mainWindowNavigation, activation: Self.mainWindowActivation,
      petCorner: composition.petCorner, petGrowth: Self.petGrowth, settings: settings,
      dictionary: dictionary,
      translation: composition.translation,
      home: HomeScreenModels(
        usage: home, recentInputs: Self.recentInputs,
        shortcutStatus: { [shortcuts = composition.shortcuts] in shortcuts.status }))
    InputHistoryScene(models: Self.inputHistory)
    PermissionOnboardingScene(sttEngine: composition.sttEngine, shortcuts: composition.shortcuts)
    ConsentSettingsScene(model: settings.consent)
  }
}
