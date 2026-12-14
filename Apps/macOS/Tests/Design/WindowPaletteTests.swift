import Testing

/// 本体ウィンドウの色（#305）
struct WindowPaletteTests {
  @Test("コントラスト比は WCAG の式どおり（白と黒で 21、同じ色で 1）")
  func contrastRatioFormula() {
    let white = SRGBColor(0xFFFFFF)
    let black = SRGBColor(0x000000)
    #expect(abs(SRGBColor.contrastRatio(white, black) - 21) < 1e-9)
    #expect(abs(SRGBColor.contrastRatio(black, white) - 21) < 1e-9)
    #expect(abs(SRGBColor.contrastRatio(white, white) - 1) < 1e-9)
    // よく知られた値: #777777 と白で約 4.48
    #expect(abs(SRGBColor.contrastRatio(SRGBColor(0x777777), white) - 4.48) < 0.01)
  }

  @Test("どの文字の色も、どの面の上でも通常の文字のコントラスト比 4.5:1 以上")
  func textContrastOnEveryBackground() {
    for text in WindowPalette.textColors {
      for background in WindowPalette.backgrounds {
        let ratio = SRGBColor.contrastRatio(text, background)
        #expect(ratio >= 4.5, "\(text.hex) on \(background.hex): \(ratio)")
      }
    }
  }

  @Test("アクセントの面の上の文字と、警告の面の上の警告の文字も 4.5:1 以上")
  func filledContrast() {
    #expect(SRGBColor.contrastRatio(WindowPalette.onAccent, WindowPalette.accent) >= 4.5)
    #expect(SRGBColor.contrastRatio(WindowPalette.warning, WindowPalette.warningFill) >= 4.5)
    #expect(SRGBColor.contrastRatio(WindowPalette.text, WindowPalette.warningFill) >= 4.5)
  }

  @Test("面は暗い順に、ウィンドウ → サイドバー → カード → 一段明るい面")
  func surfacesGetLighter() {
    let luminances = WindowPalette.backgrounds.map(\.relativeLuminance)
    #expect(luminances == luminances.sorted())
    #expect(Set(luminances).count == luminances.count)
  }

  @Test("6桁を超える値は下の6桁だけを使う")
  func hexMasking() {
    #expect(SRGBColor(0xFF12_3456).hex == 0x12_3456)
  }

  @Test("余白と角丸のトークンは小さい順に並ぶ")
  func tokensIncrease() {
    let spacing = [
      UtterSpacing.hairline, UtterSpacing.extraSmall, UtterSpacing.small, UtterSpacing.medium,
      UtterSpacing.large, UtterSpacing.extraLarge,
    ]
    #expect(spacing == spacing.sorted())
    #expect(Set(spacing).count == spacing.count)
    let radius = [UtterCornerRadius.control, UtterCornerRadius.row, UtterCornerRadius.card]
    #expect(radius == radius.sorted())
  }
}

/// 翻訳パネルの色（#443）
struct TranslationPanelPaletteTests {
  @Test("#443: ライト・ダークのどちらでも、どの文字の色もどの面の上で 4.5:1 以上")
  func textContrastInBothAppearances() {
    for palette in [TranslationPanelPalette.light, .dark] {
      for text in palette.textColors {
        for background in palette.backgrounds {
          let ratio = SRGBColor.contrastRatio(text, background)
          #expect(ratio >= 4.5, "\(text.hex) on \(background.hex): \(ratio)")
        }
      }
    }
  }

  @Test("TRN-14: アクセントの面の上の文字（「入力欄に置き換え」「訳す」）も 4.5:1 以上")
  func onAccentContrast() {
    for palette in [TranslationPanelPalette.light, .dark] {
      let ratio = SRGBColor.contrastRatio(palette.onAccent, palette.accent)
      #expect(ratio >= 4.5, "\(palette.onAccent.hex) on \(palette.accent.hex): \(ratio)")
    }
  }

  @Test("#443: 選んでいる行は、ほかの行とも面とも違う色にする")
  func selectedRowIsDistinct() {
    for palette in [TranslationPanelPalette.light, .dark] {
      #expect(Set(palette.backgrounds).count == palette.backgrounds.count)
    }
  }
}
