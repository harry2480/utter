import SwiftUI
import UtterAI
import UtterPersistence

/// 本体ウィンドウ（WIN-01, #306）。ホーム・辞書・文体・翻訳・ペット・設定をサイドバーで切り替える。
/// 「翻訳」は、本体ウィンドウの中をサイドバーごと翻訳の画面にする（TRN-14）。左上の「アプリに戻る」でホームへ戻る。
///
/// 起動時・前回の状態の復元では開かない（メニューバー常駐のアプリのため。メニューの「utter を開く」で開く, #307）。
/// 各画面の中身は #313（ホーム）・#314（辞書）・#316（文体）・#319（ペット）・#324（設定）
struct MainWindowScene: Scene {
  static let windowID = MainWindowActivation.mainWindowID

  private let navigation: MainWindowNavigation
  /// 開いている間だけ Dock と ⌘Tab に出す（#326）
  private let activation: MainWindowActivation
  @State private var pet: PetScreenModel
  private let petGrowth: PetGrowthModel
  @State private var style: StyleScreenModel
  private let settings: SettingsModels
  private let dictionary: DictionaryEditorModel
  private let home: HomeScreenModels
  private let translation: TranslationController

  /// - Parameters:
  ///   - petCorner: 画面の隅のペット。ペット画面で設定を変えたら読み直させる（#319）
  ///   - petGrowth: ペットの育成の記録（PET-05）
  ///   - navigation: 選んでいる画面。メニューの「設定…」と ⌘, でも使う（#325）
  ///   - activation: 本体ウィンドウを開いている間だけ Dock と ⌘Tab に出す（#326）
  ///   - settings: 設定画面の状態一式。「設定」に出す（#324）。文体の画面から「アプリ別」を開くときにもタブを使う（#316）
  ///   - dictionary: 辞書の編集の状態（#314）
  ///   - translation: 翻訳の流れ。「翻訳」の画面で、本体ウィンドウの中に出す（TRN-14）
  ///   - home: ホームの文字数・最近の入力の読み込みと録音ショートカット（#313, #328）
  init(
    navigation: MainWindowNavigation, activation: MainWindowActivation,
    petCorner: PetCornerPresenter, petGrowth: PetGrowthModel, settings: SettingsModels,
    dictionary: DictionaryEditorModel, translation: TranslationController, home: HomeScreenModels
  ) {
    self.home = home
    self.petGrowth = petGrowth
    self.translation = translation
    self.navigation = navigation
    self.activation = activation
    self.dictionary = dictionary
    _style = State(initialValue: StyleScreenModel(store: AppSettingsStore(defaults: .standard)))
    self.settings = settings
    _pet = State(
      initialValue: PetScreenModel(
        store: AppSettingsStore(defaults: .standard),
        library: try? CustomPetImageStore.standard(processor: ImageIOPetImageProcessor()),
        onSaved: { [petCorner] in petCorner.reloadSettings() }))
  }

  var body: some Scene {
    Window("utter", id: Self.windowID) {
      MainWindowView(
        navigation: navigation, pet: pet, petGrowth: petGrowth, style: style, settings: settings,
        dictionary: dictionary, home: home, translation: translation
      )
      // ウィンドウを閉じると中身が消えるので、開閉をここで知らせる（最小化では消えない）
      .onAppear { activation.windowOpened(Self.windowID) }
      .onDisappear { activation.windowClosed(Self.windowID) }
    }
    .defaultSize(width: 820, height: 560)
    // アプリのメニューの「設定…」（⌘,）を、本体ウィンドウの「設定」を開く項目に置き換える（#325）
    .commands {
      CommandGroup(replacing: .appSettings) {
        OpenSettingsButton(navigation: navigation, settingsNavigation: settings.navigation)
      }
    }
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

/// 本体ウィンドウの中身。左にサイドバー、右に選んでいる画面
struct MainWindowView: View {
  let navigation: MainWindowNavigation
  let pet: PetScreenModel
  let petGrowth: PetGrowthModel
  let style: StyleScreenModel
  let settings: SettingsModels
  let dictionary: DictionaryEditorModel
  let home: HomeScreenModels
  /// 翻訳の流れ。「翻訳」の画面で本体ウィンドウの中に出す（TRN-14）。`nil`（プレビュー）なら出さずに案内だけにする
  let translation: TranslationController?
  /// 翻訳を使う設定を読み直させる。設定でオンにしたあと「翻訳を開く」を押したときに増やす
  @State private var settingsReload = 0

  var body: some View {
    let _ = settingsReload
    // 翻訳を使う設定なら、「翻訳」ではサイドバーごと翻訳の画面にする（TRN-14）。使わない設定なら、設定への案内を出す
    if navigation.selection == .translation, let translation,
      AppSettingsStore(defaults: .standard).load().translationEnabled
    {
      TranslationMainWindowScreen(translation: translation, navigation: navigation)
        .frame(minWidth: 880, minHeight: 600)
        .utterSystemAppearanceWindowRoot()
    } else {
      splitView
    }
  }

  private var splitView: some View {
    // 最小の幅は、ペット画面の状態の切り替え（6つ）が省略されずに収まる幅（#319）
    NavigationSplitView {
      MainWindowSidebar(navigation: navigation)
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
    } detail: {
      MainWindowDetail(
        navigation: navigation, pet: pet, petGrowth: petGrowth, style: style, settings: settings,
        dictionary: dictionary, home: home,
        openTranslation: { settingsReload += 1 })
    }
    .frame(minWidth: 720, minHeight: 420)
    .utterWindowRoot()
  }
}

/// サイドバー。選んでいる項目は行の強調表示で分かり、VoiceOver では「選択済み」と読む
private struct MainWindowSidebar: View {
  let navigation: MainWindowNavigation

  var body: some View {
    List(
      selection: Binding(
        get: { navigation.selection },
        set: { navigation.select($0) })
    ) {
      ForEach(MainWindowRoute.allCases) { route in
        Label(route.title, systemImage: route.systemImage)
          .font(UtterTypography.rowTitle)
          .tag(route)
      }
    }
    .listStyle(.sidebar)
    .scrollContentBackground(.hidden)
    .background(UtterTheme.windowSidebar)
  }
}

/// 選んでいる画面
private struct MainWindowDetail: View {
  let navigation: MainWindowNavigation
  let pet: PetScreenModel
  let petGrowth: PetGrowthModel
  let style: StyleScreenModel
  let settings: SettingsModels
  let dictionary: DictionaryEditorModel
  let home: HomeScreenModels
  /// 「翻訳」の画面を出す（翻訳を使う設定にしたあと）
  let openTranslation: () -> Void

  private var route: MainWindowRoute { navigation.selection }

  var body: some View {
    Group {
      switch route {
      case .settings:
        // 設定はタブごとに自分でスクロールし、下に保存の問題の知らせを出すため、外側をスクロールにしない（#324）
        SettingsView(models: settings, openDictionary: { navigation.show(.dictionary) })
      default:
        ScrollView {
          VStack(alignment: .leading, spacing: UtterSpacing.large) {
            // ホームは画面の名前の代わりに挨拶を見出しにする（#313）
            Text(route == .home ? HomeScreenState.greeting : route.title)
              .font(UtterTypography.pageTitle)
              .foregroundStyle(UtterTheme.windowText)
              .accessibilityAddTraits(.isHeader)
            screen
          }
          .padding(UtterSpacing.extraLarge)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(UtterTheme.windowSurface)
      }
    }
    // ウィンドウの名前は「utter」のままにし、画面の名前はサブタイトルに出す
    .navigationTitle("utter")
    .navigationSubtitle(route.title)
  }

  @ViewBuilder private var screen: some View {
    switch route {
    case .pet:
      PetScreen(model: pet, growth: petGrowth)
    case .style:
      StyleScreen(
        model: style,
        openAppSettings: { navigation.showSettings(.apps, in: settings.navigation) })
    case .dictionary:
      DictionaryScreen(model: dictionary)
    case .translation:
      TranslationEntryScreen(
        isEnabled: { AppSettingsStore(defaults: .standard).load().translationEnabled },
        openWindow: openTranslation,
        openSettings: { navigation.showSettings(.translation, in: settings.navigation) })
    case .home:
      HomeScreen(
        models: home, settings: settings.model,
        openCostSettings: { navigation.showSettings(.ai, in: settings.navigation) },
        openPrivacySettings: { navigation.showSettings(.privacy, in: settings.navigation) },
        openRecordingSettings: { navigation.showSettings(.general, in: settings.navigation) })
    case .settings:
      // 外側をスクロールにしないため `body` で出す。ここには来ない
      EmptyView()
    }
  }
}

/// 本体ウィンドウの「設定」を開く（⌘,・メニューの「設定…」, #325）。
///
/// 本体ウィンドウを開いて（開いていれば前に出して）「設定」に切り替える。タブは前に選んでいたもののまま。
/// Dock に出ないアプリでは開いた画面が前面に来ないため、アプリを前面にする
struct OpenSettingsButton: View {
  let navigation: MainWindowNavigation
  let settingsNavigation: SettingsNavigation

  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("設定…") {
      navigation.showSettings(in: settingsNavigation)
      openWindow(id: MainWindowScene.windowID)
      bringToFront()
    }
    .keyboardShortcut(",")
  }
}

#Preview("本体ウィンドウ") {
  let defaults = UserDefaults(suiteName: "utter-main-window-preview") ?? .standard
  MainWindowView(
    navigation: MainWindowNavigation(selection: .pet),
    pet: PetScreenModel(store: AppSettingsStore(defaults: defaults)),
    petGrowth: PetGrowthModel(
      settings: { AppSettings() },
      openStore: { PetGrowthStore(database: try UtterDatabase.inMemory()) }, calendar: .current),
    style: StyleScreenModel(store: AppSettingsStore(defaults: defaults)),
    settings: SettingsModels(
      consentStore: AppSettingsStore(defaults: defaults),
      claudeAPIKeyStore: StubAPIKeyStore(), openAIAPIKeyStore: StubAPIKeyStore(),
      chatGPTAccount: ChatGPTAccountSession(store: StubChatGPTAccountStore()),
      database: AppDatabaseProvider(),
      usage: UsageEventRecorder(isEnabled: { false }, database: { throw CancellationError() }),
      sttEngine: nil, navigation: SettingsNavigation(), calendar: .current,
      askHistoryGate: InputHistoryRemovalGate()),
    dictionary: DictionaryEditorModel { throw CancellationError() },
    home: HomeScreenModels(
      usage: HomeScreenModel(calendar: .current) { .notRecording },
      recentInputs: HomeRecentInputsModel(calendar: .current) { .historyDisabled },
      shortcutStatus: { .unassigned }),
    translation: nil
  )
  .frame(width: 820, height: 560)
}

/// 本体ウィンドウの「翻訳」の画面（TRN-14）。サイドバーごと翻訳の画面にし、ツールバーの左（信号ボタンの右）に
/// 「アプリに戻る」を置く。翻訳ウィンドウと同じ状態を出し、離れたら（戻る・ウィンドウを閉じる）閉じて中身を外す
private struct TranslationMainWindowScreen: View {
  let translation: TranslationController
  let navigation: MainWindowNavigation

  var body: some View {
    (translation.mainWindowContent?() ?? AnyView(EmptyView()))
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            navigation.show(.home)
          } label: {
            Label("アプリに戻る", systemImage: "chevron.left")
              .labelStyle(.titleAndIcon)
          }
          .help("翻訳を閉じて、ホームに戻る")
        }
      }
      .navigationTitle("utter")
      .navigationSubtitle(MainWindowRoute.translation.title)
      .onAppear {
        // 録音・Edit Mode・気軽に聞くの間は開かずに通知するため、ホームへ戻す
        if !translation.showInMainWindow(leave: { navigation.show(.home) }) {
          navigation.show(.home)
        }
      }
      .onDisappear { translation.leaveMainWindow() }
  }
}
