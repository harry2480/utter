import Observation

/// 設定画面の分類。新しい設計の8つ（一般・音声入力・文章・アプリ別・翻訳・気軽に聞く・AIと料金・プライバシー）に順に分け直している
enum SettingsTab: Hashable, CaseIterable, Sendable {
  case general
  case voiceInput
  case text
  case apps
  case translation
  case ask
  case ai
  case privacy
  case usage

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
    case .usage: "使用量"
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
