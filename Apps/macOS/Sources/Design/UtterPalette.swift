import Foundation

/// sRGB の色（`0xRRGGBB`）。コントラスト比を計算できるよう、SwiftUI に依存しない値で持つ（#305）
struct SRGBColor: Hashable, Sendable {
  let hex: UInt32

  init(_ hex: UInt32) {
    self.hex = hex & 0xFF_FFFF
  }

  /// 0〜1 の成分
  var components: (red: Double, green: Double, blue: Double) {
    (
      Double((hex >> 16) & 0xFF) / 255,
      Double((hex >> 8) & 0xFF) / 255,
      Double(hex & 0xFF) / 255
    )
  }

  /// WCAG 2.x の相対輝度
  var relativeLuminance: Double {
    func linear(_ value: Double) -> Double {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let (red, green, blue) = components
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  /// WCAG 2.x のコントラスト比（1〜21）。通常の文字は 4.5 以上にする
  static func contrastRatio(_ first: SRGBColor, _ second: SRGBColor) -> Double {
    let lighter = max(first.relativeLuminance, second.relativeLuminance)
    let darker = min(first.relativeLuminance, second.relativeLuminance)
    return (lighter + 0.05) / (darker + 0.05)
  }
}

/// 本体ウィンドウ（WIN-01, #305）の色。ダーク基調で、システムの外観によらずこの色で描く。
///
/// 文字（`text`・`secondaryText`・`accent`・`warning`）は、どの面（`surface`・`sidebar`・`card`・`raised`）の上でも
/// 通常の文字のコントラスト比 4.5:1 以上になるよう選び、テストで確かめる。色だけで状態を伝えず、文言や形を添える
enum WindowPalette {
  /// ウィンドウの面（いちばん暗い）
  static let surface = SRGBColor(0x14161B)
  /// サイドバー
  static let sidebar = SRGBColor(0x1A1D23)
  /// カード
  static let card = SRGBColor(0x20232B)
  /// カードの中で一段明るい面（選んでいる項目・入力欄）
  static let raised = SRGBColor(0x2B2F39)
  /// 罫線・カードの枠。区切りの飾りで、カードの境目は面の明るさの差と余白でも分かるようにする
  /// （面との差は非テキストの基準 3:1 に届かないため、枠だけで区切りを伝えない）
  static let stroke = SRGBColor(0x383D49)
  /// 主文字
  static let text = SRGBColor(0xECEEF2)
  /// 補助文字
  static let secondaryText = SRGBColor(0xA6ACB8)
  /// アクセント（水色）。選んでいる項目・スイッチのオン
  static let accent = SRGBColor(0x7DD3FC)
  /// アクセントの面の上の文字
  static let onAccent = SRGBColor(0x0B2530)
  /// 警告の文字
  static let warning = SRGBColor(0xFFB68A)
  /// 警告の面
  static let warningFill = SRGBColor(0x3F2515)

  /// 文字の色（面の上に置くもの）
  static let textColors: [SRGBColor] = [text, secondaryText, accent, warning]
  /// 文字を置く面
  static let backgrounds: [SRGBColor] = [surface, sidebar, card, raised]
}

/// 本体ウィンドウの余白（pt, #305）。各画面に数値を直書きしない
enum UtterSpacing {
  /// 名前と補足の行の間
  static let hairline: Double = 2
  /// 文字とアイコンの間など
  static let extraSmall: Double = 4
  /// 行の中の要素の間
  static let small: Double = 8
  /// カードの中の余白・行の間
  static let medium: Double = 12
  /// カードどうし・セクションの間
  static let large: Double = 16
  /// 画面の端の余白
  static let extraLarge: Double = 24
}

/// 本体ウィンドウの部品の大きさ（pt, #305）
enum UtterMetrics {
  /// 設定の行・オン・オフの行の最小の高さ
  static let rowMinHeight: Double = 36
}

/// 本体ウィンドウの角丸（pt, #305）
enum UtterCornerRadius {
  /// カード
  static let card: Double = 12
  /// 行・選んでいる項目の面
  static let row: Double = 8
  /// 小さな部品（チップ・入力欄）
  static let control: Double = 6
}

/// 翻訳パネル（#441, #443）の色。システムの外観（ライト・ダーク）に合わせて切り替える。
///
/// パネルの背景は半透明（`InteractivePanel` の material）で後ろが透けるため、パネルの中に不透明な面を敷き、
/// 文字（`text`・`secondaryText`）がどの面（`surface`・`row`・`selectedRow`）の上でも 4.5:1 以上になるよう選ぶ。テストで確かめる
struct TranslationPanelPalette: Hashable, Sendable {
  /// パネルの面
  let surface: SRGBColor
  /// 訳案の行
  let row: SRGBColor
  /// 選んでいる訳案の行（色だけでなく、選んでいることを読み上げにも伝える）
  let selectedRow: SRGBColor
  /// 主文字（訳案）
  let text: SRGBColor
  /// 補助文字（原文・トーン名・解説）
  let secondaryText: SRGBColor

  /// 文字の色
  var textColors: [SRGBColor] { [text, secondaryText] }
  /// 文字を置く面
  var backgrounds: [SRGBColor] { [surface, row, selectedRow] }

  static let light = TranslationPanelPalette(
    surface: SRGBColor(0xF7F7F8), row: SRGBColor(0xE9EAEE), selectedRow: SRGBColor(0xD6E4F7),
    text: SRGBColor(0x1C1E22), secondaryText: SRGBColor(0x5A5F6A))
  static let dark = TranslationPanelPalette(
    surface: SRGBColor(0x1E2026), row: SRGBColor(0x2A2D35), selectedRow: SRGBColor(0x1F3A52),
    text: SRGBColor(0xECEEF2), secondaryText: SRGBColor(0xA6ACB8))
}
