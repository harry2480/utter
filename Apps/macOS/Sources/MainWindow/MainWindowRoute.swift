import Observation

/// 本体ウィンドウ（WIN-01）で切り替える画面（#306）。並び順がサイドバーの並び順。
/// 「翻訳」は翻訳ウィンドウ（別のウィンドウ）への入口（TRN-14）で、スタイルの後・ペットの前に置く
enum MainWindowRoute: String, CaseIterable, Identifiable, Sendable {
  case home
  case dictionary
  case style
  case translation
  case pet
  case settings

  var id: Self { self }

  /// サイドバーと画面の見出しに出す名前
  var title: String {
    switch self {
    case .home: "ホーム"
    case .dictionary: "辞書"
    case .style: "スタイル"
    case .translation: "翻訳"
    case .pet: "ペット"
    case .settings: "設定"
    }
  }

  /// サイドバーのアイコン（SF Symbols）
  var systemImage: String {
    switch self {
    case .home: "house"
    case .dictionary: "character.book.closed"
    case .style: "textformat"
    case .translation: "character.bubble"
    case .pet: "pawprint"
    case .settings: "gearshape"
    }
  }
}

/// 本体ウィンドウで選んでいる画面（#306）。
///
/// サイドバーの選択はここだけを読み書きする。メニューから特定の画面を開くときも `show(_:)` を使う（「utter を開く」（#307）は選んでいた画面のまま開く）。
/// `UtterApp` が1つ持ち、メニュー・⌘, からも使う（#325）
@MainActor
@Observable
final class MainWindowNavigation {
  /// 選んでいる画面。アプリを起動して最初に開いたときはホーム。
  /// Scene が持つため、ウィンドウを閉じても選んでいた画面を覚えておき、開き直すとその画面から始まる
  private(set) var selection: MainWindowRoute

  init(selection: MainWindowRoute = .home) {
    self.selection = selection
  }

  /// 画面を切り替える
  func show(_ route: MainWindowRoute) {
    selection = route
  }

  /// 「設定」を出す（⌘,・メニューの「設定…」・スタイル画面の「設定で開く」, #325）。
  /// タブを指定したら、そのタブにしてから出す。指定しなければ、前に選んでいたタブのまま
  func showSettings(_ tab: SettingsTab? = nil, in settings: SettingsNavigation) {
    if let tab { settings.show(tab) }
    show(.settings)
  }

  /// サイドバーの選択が変わったとき。⌘クリックで選択を外されても（`nil`）、今の画面のままにする
  func select(_ route: MainWindowRoute?) {
    guard let route else { return }
    show(route)
  }
}
