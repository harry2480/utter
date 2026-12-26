import AppKit
import SwiftUI

/// macOS の画面で共通に使う色（アーティファクト設計のトークン）。
///
/// 画面ごとに色を書かず、ここへ集める。HUD は常に暗い面、設定・初回設定は明暗に追従する。
enum UtterTheme {
  /// HUD の面（暗）
  static let hudSurface = Color(hex: 0x1B1D23)
  /// HUD の中の一段明るい面（キャンセルのボタン）
  static let hudRaised = Color(hex: 0x2C2F38)
  /// HUD の主文字
  static let hudText = Color(hex: 0xF2F3F5)
  /// HUD の補助文字
  static let hudSecondary = Color(hex: 0xA9AEBA)
  /// HUD の本文（一段おだやか）
  static let hudBody = Color(hex: 0xD5D8DF)
  /// レベルメーターの点灯していない部分
  static let hudTrack = Color(hex: 0x3A3E48)
  /// HUD の強調（淡青）
  static let hudAccent = Color(hex: 0x8FB4FF)
  /// 警告（クラウド送信・退避・エラー）の文字
  static let hudWarning = Color(hex: 0xFFB68A)

  /// 設定・初回設定の背景（明）。暗い外観ではシステムの背景に任せる
  static let pageBackground = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor.windowBackgroundColor
        : NSColor(srgbRed: 0xF3 / 255, green: 0xF4 / 255, blue: 0xF1 / 255, alpha: 1)
    })

  /// 明るい画面のアクセント
  static let accent = Color(hex: 0x1F4FD8)
  /// 明るい画面の警告面・文字
  static let warningFill = Color(hex: 0xFCEBDD)
  static let warningText = Color(hex: 0x8A2E08)

  // 本体ウィンドウ（WIN-01, #305）。ダーク基調で、システムの外観によらず同じ色。値は `WindowPalette`
  /// 本体ウィンドウの面
  static let windowSurface = Color(WindowPalette.surface)
  /// 本体ウィンドウのサイドバー
  static let windowSidebar = Color(WindowPalette.sidebar)
  /// 本体ウィンドウのカード
  static let windowCard = Color(WindowPalette.card)
  /// カードの中で一段明るい面
  static let windowRaised = Color(WindowPalette.raised)
  /// 罫線・カードの枠
  static let windowStroke = Color(WindowPalette.stroke)
  /// 主文字
  static let windowText = Color(WindowPalette.text)
  /// 補助文字
  static let windowSecondaryText = Color(WindowPalette.secondaryText)
  /// アクセント（水色）
  static let windowAccent = Color(WindowPalette.accent)
  /// アクセントの面の上の文字
  static let windowOnAccent = Color(WindowPalette.onAccent)
  /// 警告の文字
  static let windowWarning = Color(WindowPalette.warning)
  /// 警告の面
  static let windowWarningFill = Color(WindowPalette.warningFill)

  // 翻訳ウィンドウ（#441, #443, TRN-14）。システムの外観に合わせる。値は `TranslationPanelPalette`
  /// 翻訳ウィンドウの面
  static let translationSurface = Color(translation: \.surface)
  /// 左の列
  static let translationSidebar = Color(translation: \.sidebar)
  /// 原文のカード・入力欄
  static let translationCard = Color(translation: \.card)
  /// 訳案のカード
  static let translationRow = Color(translation: \.row)
  /// 選んでいる項目
  static let translationSelectedRow = Color(translation: \.selectedRow)
  /// 罫線・枠
  static let translationStroke = Color(translation: \.stroke)
  /// 主文字
  static let translationText = Color(translation: \.text)
  /// 補助文字
  static let translationSecondaryText = Color(translation: \.secondaryText)
  /// アクセント
  static let translationAccent = Color(translation: \.accent)
  /// アクセントの面の上の文字
  static let translationOnAccent = Color(translation: \.onAccent)

  /// ペットの線と目（#318）。明暗どちらの背景でも同じ色で描く
  static let petInk = Color(hex: 0x3B2A20)
  /// ペットの目の光
  static let petEyeHighlight = Color(hex: 0xFFFFFF)
  /// ペットの頬
  static let petBlush = Color(hex: 0xFF8FA3)
  /// ペットの開いた口の中
  static let petMouth = Color(hex: 0x8A3A45)
  /// ペットの鼻
  static let petNose = Color(hex: 0xE0707F)
  /// ねこの毛（茶トラ）
  static let catFur = Color(hex: 0xF2A65A)
  /// ねこの耳の内側
  static let catInnerEar = Color(hex: 0xF7C6B8)
  /// いぬの毛（#330）
  static let dogFur = Color(hex: 0xD49A5E)
  /// いぬのたれ耳
  static let dogEar = Color(hex: 0x8A5A33)
  /// いぬの口のまわり
  static let dogMuzzle = Color(hex: 0xF6E7CF)
  /// いぬの鼻
  static let dogNose = Color(hex: 0x2B211C)
  /// ひよこの体（#330）
  static let chickBody = Color(hex: 0xFFD54A)
  /// ひよこの羽
  static let chickWing = Color(hex: 0xF2B62B)
  /// ひよこのくちばしと足
  static let chickBeak = Color(hex: 0xF08A24)
  /// スライムの体（#330）
  static let slimeBody = Color(hex: 0x74C7F2)
  /// スライムの光
  static let slimeShine = Color(hex: 0xE6F6FF)
  /// スライムの線と目（体が青いため、ほかのペットより青寄りの暗い色）
  static let slimeInk = Color(hex: 0x1E3A5F)
  /// うさぎの毛（PET-07）
  static let rabbitFur = Color(hex: 0xF3E9E2)
  /// うさぎの耳の内側
  static let rabbitInnerEar = Color(hex: 0xF5B5BE)
  /// きつねの毛（PET-07）
  static let foxFur = Color(hex: 0xE9813F)
  /// きつねの頬・おなか・しっぽの先
  static let foxWhite = Color(hex: 0xFFF6EA)
  /// きつねの耳の内側
  static let foxInnerEar = Color(hex: 0x5A3524)
  /// ペンギンの体（PET-07）
  static let penguinBody = Color(hex: 0x4B6A9B)
  /// ペンギンの顔とおなか
  static let penguinBelly = Color(hex: 0xFFFFFF)
  /// ペンギンの線と目
  static let penguinInk = Color(hex: 0x24324D)
  /// ペンギンとふくろうのくちばしと足
  static let petBeak = Color(hex: 0xF0A030)
  /// ちびりゅうの体（PET-07）
  static let dragonSkin = Color(hex: 0x7CC48A)
  /// ちびりゅうの口のまわりとおなか
  static let dragonBelly = Color(hex: 0xF5E9A8)
  /// ちびりゅうの角
  static let dragonHorn = Color(hex: 0xF6E7CF)
  /// ふくろうの体（PET-07）
  static let owlFeather = Color(hex: 0xA98467)
  /// ふくろうの目のまわり
  static let owlFace = Color(hex: 0xFBF1DF)
  /// ふくろうの羽
  static let owlWing = Color(hex: 0x7E5F49)
  /// ことだまの体（PET-07）
  static let kotodamaBody = Color(hex: 0xEAF4FF)
  /// ことだまの光
  static let kotodamaShine = Color(hex: 0xFFFFFF)
  /// ことだまの線と目
  static let kotodamaInk = Color(hex: 0x24324D)
  /// ぷるスライムの体（PET-07）
  static let jellyBody = Color(hex: 0x9BE0B4)
  /// ぷるスライムの光と泡
  static let jellyShine = Color(hex: 0xF0FFF6)
  /// ぷるスライムの線と目
  static let jellyInk = Color(hex: 0x1F4A38)
  /// おばけの体（PET-07）
  static let ghostBody = Color(hex: 0xF7F5FF)
  /// おばけの線と目
  static let ghostInk = Color(hex: 0x3D3560)
  /// ロボの体（PET-07）
  static let robotShell = Color(hex: 0xC3CED8)
  /// ロボの顔の画面
  static let robotScreen = Color(hex: 0xF3FAFF)
  /// ロボのアンテナ・腕・ねじ
  static let robotAccent = Color(hex: 0x6FB1E0)
  /// ほしロボの体
  static let starRobotShell = Color(hex: 0x6C78C9)
  /// ほしロボの星・腕・ねじ
  static let starRobotAccent = Color(hex: 0xFFD65C)
  /// モニターロボの体
  static let monitorRobotShell = Color(hex: 0x8C93A3)
  /// モニターロボの暗い画面
  static let monitorRobotScreen = Color(hex: 0x1C2738)
  /// モニターロボの画面に映る目と口
  static let monitorRobotFace = Color(hex: 0x7CF0D8)
  /// モニターロボのアンテナ・腕・ねじ
  static let monitorRobotAccent = Color(hex: 0xF08A5D)
  /// ももいろロボの体
  static let pinkRobotShell = Color(hex: 0xF7B6CB)
  /// ももいろロボのハート・腕・ねじ
  static let pinkRobotAccent = Color(hex: 0xE8658F)

  // 段階ごとの飾り（PET-06）
  /// 成熟期からの額のしるしと、長く話す姿の音符
  static let petMark = Color(hex: 0x7DD3FC)
  /// 成熟期からの胸の毛
  static let petChest = Color(hex: 0xFFF9F0)
  /// 長く話す姿の首巻き
  static let petScarfLong = Color(hex: 0x1F6FB8)
  /// こまめに話す姿の首巻き
  static let petScarfShort = Color(hex: 0x7A5BD0)
  /// 首巻きの留め具
  static let petClasp = Color(hex: 0xF0C05A)
  /// こまめに話す姿の双葉
  static let petLeaf = Color(hex: 0x8FCB8A)
  /// 着せ替えのアイテムの色（PET-08）
  static let itemRed = Color(hex: 0xE05A5A)
  static let itemOrange = Color(hex: 0xF0944A)
  static let itemYellow = Color(hex: 0xFFD257)
  static let itemGreen = Color(hex: 0x7DBE74)
  static let itemBlue = Color(hex: 0x5B9BE0)
  static let itemPurple = Color(hex: 0x8A6FD1)
  static let itemPink = Color(hex: 0xF59BB6)
  static let itemWhite = Color(hex: 0xFFFFFF)
  static let itemGray = Color(hex: 0xB4BCC8)
  static let itemDark = Color(hex: 0x2B2E38)
  static let itemBrown = Color(hex: 0x7A4B2E)
  static let itemStraw = Color(hex: 0xF2D489)
  /// 体の色を変える着せ替え（PET-08）
  static let petTintPastel = Color(hex: 0xFFC4DA)
  static let petTintMint = Color(hex: 0xA9EBCB)
  static let petTintNight = Color(hex: 0x8C9BEB)
  static let petTintGold = Color(hex: 0xFFCF4D)
  /// 森のたまごの殻と模様（PET-07）
  static let eggForest = Color(hex: 0xDDEFC8)
  static let eggForestPattern = Color(hex: 0x86B96B)
  /// 空のたまごの殻と模様
  static let eggSky = Color(hex: 0xD6ECFB)
  static let eggSkyPattern = Color(hex: 0x74B4E3)
  /// お祝いのたまごの殻と模様
  static let eggCelebration = Color(hex: 0xFFE6BF)
  static let eggCelebrationPattern = Color(hex: 0xEE8F6A)
  /// ことばのたまごの殻と模様
  static let eggWord = Color(hex: 0xE6DEFB)
  static let eggWordPattern = Color(hex: 0x9A83DB)
}

/// 本体ウィンドウの見出しの文字（#305）。各画面にフォントを直書きしない
enum UtterTypography {
  /// 画面の見出し（ホーム・辞書など）
  static let pageTitle = Font.title2.weight(.semibold)
  /// セクションの見出し
  static let sectionTitle = Font.headline
  /// セクションの説明・行の補足
  static let caption = Font.callout
  /// 行の名前
  static let rowTitle = Font.body
}

extension Color {
  /// `SRGBColor` の色（#305）
  init(_ color: SRGBColor) {
    self.init(hex: color.hex)
  }

  /// 外観（ライト・ダーク）で `TranslationPanelPalette` の色を切り替える
  fileprivate init(translation color: KeyPath<TranslationPanelPalette, SRGBColor>) {
    let lightColor = TranslationPanelPalette.light[keyPath: color]
    let darkColor = TranslationPanelPalette.dark[keyPath: color]
    self.init(
      nsColor: NSColor(name: nil) { appearance in
        let color =
          appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        let (red, green, blue) = color.components
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
      })
  }

  fileprivate init(hex: UInt32) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255)
  }
}
