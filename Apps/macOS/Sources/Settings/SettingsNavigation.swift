import Observation

/// 設定画面の分類。新しい設計の8つ（一般・音声入力・文章・アプリ別・翻訳・気軽に聞く・AIと料金・プライバシー）に順に分け直している
enum SettingsTab: Hashable, CaseIterable, Sendable {
  case general
  case voiceInput
  case styleAndDictionary
  case refinement
  case translation
  case ask
  case apps
  case privacy
  case usage

  var title: String {
    switch self {
    case .general: "一般"
    case .voiceInput: "音声入力"
    case .styleAndDictionary: "文体と辞書"
    case .refinement: "整形の実行先と費用"
    case .translation: "翻訳"
    case .ask: "気軽に聞く"
    case .apps: "アプリ別の設定"
    case .privacy: "プライバシー"
    case .usage: "使用量"
    }
  }

  var systemImage: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .voiceInput: "mic"
    case .styleAndDictionary: "character.book.closed"
    case .refinement: "text.badge.checkmark"
    case .translation: "character.bubble"
    case .ask: "bubble.left.and.text.bubble.right"
    case .apps: "app.badge"
    case .privacy: "hand.raised"
    case .usage: "chart.bar"
    }
  }
}

/// 設定画面で選んでいるタブ。ほかの画面から特定のタブを開くとき（本体ウィンドウのスタイル画面からアプリ別の設定, #316）も `show(_:)` を使う
@MainActor
@Observable
final class SettingsNavigation {
  private(set) var selection: SettingsTab

  init(selection: SettingsTab = .general) {
    self.selection = selection
  }

  func show(_ tab: SettingsTab) {
    selection = tab
  }
}
