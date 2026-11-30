import SwiftUI

/// 本体ウィンドウ（WIN-01, #306）。ホーム・辞書・スタイル・ペット・設定をサイドバーで切り替える。
///
/// 起動時・前回の状態の復元では開かない（メニューバー常駐のアプリのため。開く項目は #307）。
/// 各画面の中身は #313・#314・#316・#319・#324 で作る
struct MainWindowScene: Scene {
  static let windowID = "main"

  @State private var navigation = MainWindowNavigation()

  var body: some Scene {
    Window("utter", id: Self.windowID) {
      MainWindowView(navigation: navigation)
    }
    .defaultSize(width: 820, height: 560)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

/// 本体ウィンドウの中身。左にサイドバー、右に選んでいる画面
struct MainWindowView: View {
  let navigation: MainWindowNavigation

  var body: some View {
    NavigationSplitView {
      MainWindowSidebar(navigation: navigation)
        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
    } detail: {
      MainWindowDetail(route: navigation.selection)
    }
    .frame(minWidth: 640, minHeight: 420)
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

/// 選んでいる画面。今は見出しだけ（中身は画面ごとの Issue で作る）
private struct MainWindowDetail: View {
  let route: MainWindowRoute

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: UtterSpacing.large) {
        Text(route.title)
          .font(UtterTypography.pageTitle)
          .foregroundStyle(UtterTheme.windowText)
          .accessibilityAddTraits(.isHeader)
        UtterSectionHeader(title: "準備中", subtitle: "この画面の中身は今後追加します")
      }
      .padding(UtterSpacing.extraLarge)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(UtterTheme.windowSurface)
    // ウィンドウの名前は「utter」のまま（既存の設定のウィンドウと見分けるため）にし、画面の名前はサブタイトルに出す
    .navigationTitle("utter")
    .navigationSubtitle(route.title)
  }
}

#Preview("本体ウィンドウ") {
  MainWindowView(navigation: MainWindowNavigation(selection: .pet))
    .frame(width: 820, height: 560)
}
