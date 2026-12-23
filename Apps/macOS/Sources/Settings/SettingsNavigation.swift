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

/// 設定画面で選んでいるタブ。ほかの画面から特定のタブを開くとき（本体ウィンドウの文体の画面からアプリ別の設定, #316）も `show(_:)` を使う
@MainActor
@Observable
final class SettingsNavigation {
  private(set) var selection: SettingsTab
  /// 「設定を探す」に打った文字。空でなければ、タブの中身の代わりに見つけた項目を出す
  var searchText = "" {
    // 探し始めたら前に選んだまとまりを忘れる（探すのをやめて戻ったときに、そこへ飛ばない）
    didSet { if isSearching { section = nil } }
  }
  /// 見つけた項目を選んだときに、タブの中で出すまとまりの見出し
  private(set) var section: String?

  var isSearching: Bool { searchText.contains { !$0.isWhitespace } }

  /// 「AIと料金」の、Claude への送信を許可するスイッチの見出し。パネルの「送信の許可を開く…」もここを開く
  nonisolated static let claudeConsentSection = "Claude へ送ってよいもの"

  init(selection: SettingsTab = .general) {
    self.selection = selection
  }

  func show(_ tab: SettingsTab) {
    selection = tab
    section = nil
    searchText = ""
  }

  /// 「設定を探す」で見つけた項目がある場所を開く
  func show(_ item: SettingsSearchItem) {
    show(item.tab)
    section = item.section
  }

  /// Claude への送信を許可するスイッチがある場所を開く（AC-06）。
  /// 上にある使用量は読み終えると背が伸びるため、`prepare` で読み終えてから位置を送る
  func showClaudeConsent(after prepare: () async -> Void) async {
    show(.ai)
    await prepare()
    // 待つ間にほかのタブを選んだ・探し始めたなら、送らない
    guard selection == .ai, !isSearching else { return }
    section = Self.claudeConsentSection
  }

  /// 画面を離れたとき。次に開いたときに、前の検索と位置を持ち越さない
  func screenDisappeared() {
    section = nil
    searchText = ""
  }
}
