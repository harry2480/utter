import SwiftUI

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

/// 本体ウィンドウのセクション見出し（#305）。見出しと、必要なら説明を出す
struct UtterSectionHeader: View {
  let title: String
  var subtitle: String?

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraSmall) {
      Text(title)
        .font(UtterTypography.sectionTitle)
        .foregroundStyle(UtterTheme.windowText)
        .accessibilityAddTraits(.isHeader)
      if let subtitle {
        Text(subtitle)
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// 本体ウィンドウのカード（#305）。行を縦に並べ、枠と角丸で区切る。行の間には `UtterCardDivider` を置く
struct UtterCard<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      content
    }
    .padding(.horizontal, UtterSpacing.medium)
    .padding(.vertical, UtterSpacing.small)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      UtterTheme.windowCard,
      in: RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
        .strokeBorder(UtterTheme.windowStroke, lineWidth: 1)
    )
  }
}

/// カードの中の行の区切り（#305）
struct UtterCardDivider: View {
  var body: some View {
    Rectangle()
      .fill(UtterTheme.windowStroke)
      .frame(height: 1)
      .accessibilityHidden(true)
  }
}

/// 設定の行（#305）。左に名前と補足、右に値や操作部品（`accessory`）を置く。
/// VoiceOver では名前と補足を1つにまとめて読み、操作部品は別の要素として残す
struct UtterSettingRow<Accessory: View>: View {
  let title: String
  var detail: String?
  @ViewBuilder let accessory: Accessory

  var body: some View {
    HStack(alignment: .center, spacing: UtterSpacing.medium) {
      UtterRowLabel(title: title, detail: detail)
      Spacer(minLength: UtterSpacing.small)
      accessory
        .foregroundStyle(UtterTheme.windowSecondaryText)
    }
    .frame(minHeight: 36)
    .padding(.vertical, UtterSpacing.extraSmall)
  }
}

extension UtterSettingRow where Accessory == EmptyView {
  /// 操作部品のない行
  init(title: String, detail: String? = nil) {
    self.init(title: title, detail: detail) { EmptyView() }
  }
}

/// オン・オフの行（#305）。`Toggle` を使い、行の名前をスイッチのラベルにする（VoiceOver ではスイッチとして名前・状態を読む）。
/// オン・オフは色だけでなく、スイッチのつまみの位置でも分かる
struct UtterToggleRow: View {
  let title: String
  var detail: String?
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) {
      UtterRowLabel(title: title, detail: detail)
    }
    .toggleStyle(.switch)
    .tint(UtterTheme.windowAccent)
    .frame(minHeight: 36)
    .padding(.vertical, UtterSpacing.extraSmall)
  }
}

/// 行の名前と補足
private struct UtterRowLabel: View {
  let title: String
  let detail: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .font(UtterTypography.rowTitle)
        .foregroundStyle(UtterTheme.windowText)
      if let detail {
        Text(detail)
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

#Preview("共通部品") {
  @Previewable @State var isOn = true
  @Previewable @State var isOff = false
  VStack(alignment: .leading, spacing: UtterSpacing.large) {
    Text("ペット")
      .font(UtterTypography.pageTitle)
      .foregroundStyle(UtterTheme.windowText)
    UtterSectionHeader(title: "表示", subtitle: "録音の状態に合わせて表情が変わります")
    UtterCard {
      UtterToggleRow(title: "ペットを表示する", detail: "既定はオフです", isOn: $isOn)
      UtterCardDivider()
      UtterToggleRow(title: "録音中と処理中だけ表示", isOn: $isOff)
      UtterCardDivider()
      UtterSettingRow(title: "大きさ", detail: "小・中・大から選びます") {
        Text("中")
      }
      UtterCardDivider()
      UtterSettingRow(title: "選んでいるペット") {
        Text("ねこ")
          .padding(.horizontal, UtterSpacing.small)
          .padding(.vertical, 2)
          .foregroundStyle(UtterTheme.windowOnAccent)
          .background(
            UtterTheme.windowAccent,
            in: RoundedRectangle(cornerRadius: UtterCornerRadius.control, style: .continuous))
      }
    }
    Text("送信に同意していません")
      .font(UtterTypography.caption)
      .foregroundStyle(UtterTheme.windowWarning)
      .padding(UtterSpacing.small)
      .background(
        UtterTheme.windowWarningFill,
        in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
  }
  .padding(UtterSpacing.extraLarge)
  .frame(width: 520)
  .background(UtterTheme.windowSurface)
  .preferredColorScheme(.dark)
}
