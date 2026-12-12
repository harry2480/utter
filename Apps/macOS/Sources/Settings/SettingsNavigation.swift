import Observation

/// 設定画面のタブ（設計の6タブ）
enum SettingsTab: Hashable, CaseIterable, Sendable {
  case recording
  case styleAndDictionary
  case refinement
  case translation
  case ask
  case apps
  case privacy
  case speechRecognition
  case usage

  var title: String {
    switch self {
    case .recording: "録音とショートカット"
    case .styleAndDictionary: "文体と辞書"
    case .refinement: "整形の実行先と費用"
    case .translation: "翻訳"
    case .ask: "気軽に聞く"
    case .apps: "アプリ別の設定"
    case .privacy: "プライバシー"
    case .speechRecognition: "認識モデルと省電力"
    case .usage: "使用量"
    }
  }

  var systemImage: String {
    switch self {
    case .recording: "mic"
    case .styleAndDictionary: "character.book.closed"
    case .refinement: "text.badge.checkmark"
    case .translation: "character.bubble"
    case .ask: "bubble.left.and.text.bubble.right"
    case .apps: "app.badge"
    case .privacy: "hand.raised"
    case .speechRecognition: "waveform"
    case .usage: "chart.bar"
    }
  }
}

/// 設定画面で選んでいるタブ。ほかの画面から特定のタブを開くとき（本体ウィンドウのスタイル画面からアプリ別の設定, #316）も `show(_:)` を使う
@MainActor
@Observable
final class SettingsNavigation {
  private(set) var selection: SettingsTab

  init(selection: SettingsTab = .recording) {
    self.selection = selection
  }

  func show(_ tab: SettingsTab) {
    selection = tab
  }
}
