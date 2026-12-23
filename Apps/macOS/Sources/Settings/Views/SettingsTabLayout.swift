import SwiftUI

/// 設定のタブの中身（#334, #335, #336）。見出しとカード（`UtterCard`）を縦に並べ、タブごとにスクロールする。
/// 本体ウィンドウのほかの画面と同じ面の色・余白にそろえる。保存の問題の知らせは `SettingsView` が下に出す
struct SettingsTabPage<Content: View>: View {
  @Environment(\.settingsSection) private var section
  @ViewBuilder let content: Content

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
          content
        }
        .padding(UtterSpacing.extraLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .task(id: section) {
        // 「設定を探す」で選んだまとまりまで送る。今の設定では出していないまとまりなら、先頭のまま
        if let section { proxy.scrollTo(section, anchor: .top) }
      }
    }
    .background(UtterTheme.windowSurface)
  }
}

/// 設定のひとまとまり。見出し（`UtterSectionHeader`）・行を入れたカード（`UtterCard`）・カードの下の説明を並べる。
/// 行の間には `UtterCardDivider` を置く
struct SettingsCardSection<Content: View>: View {
  let title: String
  var subtitle: String?
  /// カードの下に出す説明
  var footer: String?
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(title: title, subtitle: subtitle)
      UtterCard {
        content
      }
      if let footer {
        SettingsCaption(footer)
      }
    }
    .id(title)
  }
}

extension EnvironmentValues {
  /// タブを開いたときに出すまとまりの見出し（`SettingsNavigation.section`）
  @Entry var settingsSection: String?
}

/// カードの中の、共通の設定の行（名前と操作部品）に収まらない行（「追加」のボタンの並び・入力欄を並べた行など）。
/// 共通の行と同じ高さと上下の余白をとる
struct SettingsPlainRow<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack {
      content
    }
    .frame(minHeight: UtterMetrics.rowMinHeight)
    .padding(.vertical, UtterSpacing.extraSmall)
  }
}

/// カードの中の小さな見出し
struct SettingsSubheading: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(UtterTypography.rowTitle.bold())
      .foregroundStyle(UtterTheme.windowText)
      .padding(.top, UtterSpacing.small)
      .accessibilityAddTraits(.isHeader)
  }
}

/// 設定の説明の文。カードの中の行の下とカードの下に置く
struct SettingsCaption: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowSecondaryText)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, UtterSpacing.extraSmall)
  }
}

/// 入力欄の下に出す問題の文言。フッターの「各タブの赤字を確認してください」に合わせて赤で出す
struct IssueText: View {
  let issues: [SettingsIssue]

  var body: some View {
    ForEach(issues, id: \.self) { issue in
      SettingsErrorText(issue.message)
    }
  }
}

/// 設定の失敗の文言（赤）
struct SettingsErrorText: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(UtterTypography.caption)
      .foregroundStyle(.red)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, UtterSpacing.extraSmall)
  }
}

/// 保存はできるが知らせておくことの文言
struct NoticeText: View {
  let notice: SettingsNotice

  var body: some View {
    Label(notice.message, systemImage: "info.circle")
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowSecondaryText)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, UtterSpacing.extraSmall)
  }
}

/// 設定の文字の欄。打っている間は保存せず、Enter を押すか、ほかの欄に移るか、画面を離れたときに保存する
struct SettingsTextField: View {
  let model: SettingsModel
  let placeholder: String
  @Binding var text: String
  @FocusState private var isFocused: Bool

  var body: some View {
    TextField(
      placeholder,
      text: Binding(get: { text }, set: { newValue in model.type { text = newValue } })
    )
    .focused($isFocused)
    .onSubmit { model.saveImmediately() }
    .onChange(of: isFocused) { _, focused in
      if !focused { model.saveImmediately() }
    }
    .onDisappear { model.saveImmediately() }
  }
}

extension View {
  /// 設定の行の右に置く入力欄。行の操作部品の補助文字の色を上書きし、入力した文字を主文字の色で出す
  func settingsField(width: Double) -> some View {
    textFieldStyle(.roundedBorder)
      .foregroundStyle(UtterTheme.windowText)
      .frame(width: width)
  }
}
