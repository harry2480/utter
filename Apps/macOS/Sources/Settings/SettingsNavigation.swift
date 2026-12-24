import Observation

/// 設定画面の8つの分類
enum SettingsTab: Hashable, CaseIterable, Sendable {
  case general
  case voiceInput
  case text
  case apps
  case translation
  case ask
  case ai
  case privacy

  var title: String {
    switch self {
    case .general: "一般"
    case .voiceInput: "音声入力"
    case .text: "文章"
    case .apps: "アプリ別"
    case .translation: "翻訳"
    case .ask: "気軽に聞く"
    case .ai: "AIと料金"
    case .privacy: "プライバシー"
    }
  }

  var systemImage: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .voiceInput: "mic"
    case .text: "text.alignleft"
    case .apps: "app.badge"
    case .translation: "character.bubble"
    case .ask: "bubble.left.and.text.bubble.right"
    case .ai: "sparkles"
    case .privacy: "hand.raised"
    }
  }
}

/// 設定画面で選んでいるタブ。ほかの画面から特定のタブを開くとき（本体ウィンドウのスタイル画面からアプリ別の設定, #316）も `show(_:)` を使う
@MainActor
@Observable
final class SettingsNavigation {
  private(set) var selection: SettingsTab
  /// 「設定を探す」に打った文字。空でなければ、タブの中身の代わりに見つけた項目を出す
  var searchText = "" {
    // 探し始めたら前に選んだまとまりを忘れる（探すのをやめて戻ったときに、そこへ飛ばない）
    didSet {
      if isSearching { section = nil }
      // 入力欄は、文字が変わらなくても同じ値を入れ直すことがある
      if searchText != oldValue { openGeneration += 1 }
    }
  }
  /// 見つけた項目を選んだときに、タブの中で出すまとまりの見出し
  private(set) var section: String?

  /// 見つけた項目を開く操作の世代。待つ間に変わったら、その操作では移らない
  @ObservationIgnored private var openGeneration = 0

  var isSearching: Bool { searchText.contains { !$0.isWhitespace } }

  init(selection: SettingsTab = .general) {
    self.selection = selection
  }

  func show(_ tab: SettingsTab) {
    openGeneration += 1
    selection = tab
    section = nil
    searchText = ""
  }

  /// 「設定を探す」で見つけた項目がある場所を開く
  func show(_ item: SettingsSearchItem) {
    show(item.tab)
    section = item.section
  }

  /// `prepare` を待ってから、見つけた項目がある場所を開く。
  /// 待つ間に別の項目を選んだ・打ち直した・ほかのタブを選んだ・設定を離れたなら、移らない
  func show(_ item: SettingsSearchItem, after prepare: @MainActor () async -> Void) async {
    openGeneration += 1
    let generation = openGeneration
    await prepare()
    guard generation == openGeneration else { return }
    show(item)
  }

  /// 画面を離れたとき。次に開いたときに、前の検索と位置を持ち越さない
  func screenDisappeared() {
    openGeneration += 1
    section = nil
    searchText = ""
  }
}
