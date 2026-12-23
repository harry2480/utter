import SwiftUI

/// 「設定を探す」で見つけた項目。分類ごとに並べ、押すとその場所を開く
struct SettingsSearchResults: View {
  let items: [SettingsSearchItem]
  let open: (SettingsSearchItem) -> Void

  var body: some View {
    if items.isEmpty {
      ContentUnavailableView(
        "見つかりませんでした", systemImage: "magnifyingglass", description: Text("別の言葉で探してください。")
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      SettingsTabPage {
        SettingsCaption("\(items.count)件見つかりました")
        ForEach(SettingsTab.allCases, id: \.self) { tab in
          let found = items.filter { $0.tab == tab }
          if !found.isEmpty {
            SettingsCardSection(title: tab.title) {
              ForEach(found, id: \.self) { item in
                if item != found.first { UtterCardDivider() }
                row(item)
              }
            }
          }
        }
      }
    }
  }

  private func row(_ item: SettingsSearchItem) -> some View {
    Button {
      open(item)
    } label: {
      UtterSettingRow(title: item.title, detail: item.section == item.title ? nil : item.section) {
        Image(systemName: "chevron.right")
          .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("設定の場所を開きます")
  }
}
