import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 記念カードの見た目を選んで、画像として書き出す（PET-11）。利用者が選んだ場所に保存するだけで、送信しない
struct PetMemoryCardSheet: View {
  @State var card: PetMemoryCard
  let close: () -> Void

  @Environment(\.customPetImages) private var customPetImages
  @State private var saveFailed = false

  /// 見本の一辺の上限（pt）
  private static let previewSide = 340.0

  var body: some View {
    let size = card.layout.size
    let scale = min(1, Self.previewSide / max(size.width, size.height))
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "記念カード", subtitle: "選んだ場所に画像を保存します。送信はしません。話した内容や入力先は載りません")
      PetMemoryCardView(card: card)
        .scaleEffect(scale)
        .frame(width: size.width * scale, height: size.height * scale)
        .frame(maxWidth: .infinity, minHeight: Self.previewSide)
      UtterCard {
        if card.pet.name != nil {
          UtterToggleRow(title: "ペットの名前", isOn: $card.showsName)
          UtterCardDivider()
        }
        if card.entry.inputCount > 0 {
          UtterToggleRow(title: "使った量", detail: "その日の文字数と回数", isOn: $card.showsAmount)
          UtterCardDivider()
        }
        if !card.eventTexts.isEmpty {
          UtterToggleRow(title: "できごと", isOn: $card.showsEvents)
          UtterCardDivider()
        }
        UtterSettingRow(title: "背景") {
          Picker("背景", selection: $card.background) {
            ForEach(PetMemoryCard.Background.allCases, id: \.self) { Text($0.displayName).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterSettingRow(title: "形") {
          Picker("形", selection: $card.layout) {
            ForEach(PetMemoryCard.Layout.allCases, id: \.self) { Text($0.displayName).tag($0) }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .fixedSize()
        }
      }
      if saveFailed {
        Text("画像を保存できませんでした。別の場所を選んで、もう一度保存してください")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowWarning)
      }
      HStack {
        Spacer()
        Button("閉じる", action: close).keyboardShortcut(.cancelAction)
        Button("画像を保存…", action: save).keyboardShortcut(.defaultAction)
      }
    }
    .padding(UtterSpacing.large)
    .frame(width: 480)
    .background(UtterTheme.windowSurface)
  }

  private func save() {
    saveFailed = false
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = card.fileName
    panel.message = "記念カードの保存先を選んでください"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      guard let data = card.pngData(customPetImages: customPetImages) else {
        saveFailed = true
        return
      }
      try data.write(to: url, options: .atomic)
      close()
    } catch {
      saveFailed = true
    }
  }
}
