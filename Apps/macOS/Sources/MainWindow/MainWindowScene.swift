import SwiftUI
import UtterAI
import UtterPersistence

/// 本体ウィンドウ（WIN-01, #306）。ホーム・辞書・スタイル・ペット・設定をサイドバーで切り替える。
///
/// 起動時・前回の状態の復元では開かない（メニューバー常駐のアプリのため。開く項目は #307）。
/// 各画面の中身は #313・#314・#316・#319・#324 で作る
struct MainWindowScene: Scene {
  static let windowID = "main"

  @State private var navigation = MainWindowNavigation()
  @State private var pet: PetScreenModel
  @State private var style: StyleScreenModel
  private let settings: SettingsModels
  private let dictionary: DictionaryEditorModel

  /// - Parameters:
  ///   - petCorner: 画面の隅のペット。ペット画面で設定を変えたら読み直させる（#319）
  ///   - settings: 設定画面の状態一式。「設定」に出し（#324）、設定のウィンドウと共有する。
  ///     スタイル画面から「アプリ別の設定」を開くときにもタブを使う（#316）
  ///   - dictionary: 辞書の編集の状態。旧辞書ウィンドウと共有する（#314）
  init(
    petCorner: PetCornerPresenter, settings: SettingsModels, dictionary: DictionaryEditorModel
  ) {
    self.dictionary = dictionary
    _style = State(initialValue: StyleScreenModel(store: AppSettingsStore(defaults: .standard)))
    self.settings = settings
    _pet = State(
      initialValue: PetScreenModel(
        store: AppSettingsStore(defaults: .standard),
        onSaved: { [petCorner] in petCorner.reloadSettings() }))
  }

  var body: some Scene {
    Window("utter", id: Self.windowID) {
      MainWindowView(
        navigation: navigation, pet: pet, style: style, settings: settings, dictionary: dictionary)
    }
    .defaultSize(width: 820, height: 560)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

/// 本体ウィンドウの中身。左にサイドバー、右に選んでいる画面
struct MainWindowView: View {
  let navigation: MainWindowNavigation
  let pet: PetScreenModel
  let style: StyleScreenModel
  let settings: SettingsModels
  let dictionary: DictionaryEditorModel

  var body: some View {
    // 最小の幅は、ペット画面の状態の切り替え（6つ）が省略されずに収まる幅（#319）
    NavigationSplitView {
      MainWindowSidebar(navigation: navigation)
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
    } detail: {
      MainWindowDetail(
        route: navigation.selection, pet: pet, style: style, settings: settings,
        dictionary: dictionary)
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

/// 選んでいる画面。中身のまだない画面は見出しだけ（画面ごとの Issue で作る）
private struct MainWindowDetail: View {
  let route: MainWindowRoute
  let pet: PetScreenModel
  let style: StyleScreenModel
  let settings: SettingsModels
  let dictionary: DictionaryEditorModel

  var body: some View {
    Group {
      switch route {
      case .settings:
        // 設定はタブごとに自分でスクロールし、下に「保存」を置くため、外側をスクロールにしない（#324）
        SettingsView(models: settings, layout: .topTabs)
      default:
        ScrollView {
          VStack(alignment: .leading, spacing: UtterSpacing.large) {
            Text(route.title)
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
    // ウィンドウの名前は「utter」のまま（既存の設定のウィンドウと見分けるため）にし、画面の名前はサブタイトルに出す
    .navigationTitle("utter")
    .navigationSubtitle(route.title)
  }

  @ViewBuilder private var screen: some View {
    switch route {
    case .pet:
      PetScreen(model: pet)
    case .style:
      StyleScreen(model: style, settingsNavigation: settings.navigation)
    case .dictionary:
      DictionaryScreen(model: dictionary)
    case .home, .settings:
      UtterSectionHeader(title: "準備中", subtitle: "この画面の中身は今後追加します")
    }
  }
}

#Preview("本体ウィンドウ") {
  let defaults = UserDefaults(suiteName: "utter-main-window-preview") ?? .standard
  MainWindowView(
    navigation: MainWindowNavigation(selection: .pet),
    pet: PetScreenModel(store: AppSettingsStore(defaults: defaults)),
    style: StyleScreenModel(store: AppSettingsStore(defaults: defaults)),
    settings: SettingsModels(
      claudeAPIKeyStore: StubAPIKeyStore(), openAIAPIKeyStore: StubAPIKeyStore(),
      chatGPTAccount: ChatGPTAccountSession(store: StubChatGPTAccountStore()),
      database: AppDatabaseProvider(), sttEngine: nil, navigation: SettingsNavigation()),
    dictionary: DictionaryEditorModel { throw CancellationError() }
  )
  .frame(width: 820, height: 560)
}
