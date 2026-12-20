import AppKit
import SwiftUI

extension View {
  /// 本体ウィンドウ（WIN-01）のルートに付ける。外観をダークに固定し、面の色を敷く（#305）。
  ///
  /// 部品の色は固定値だが、スイッチ・入力欄・色を指定しない文字などシステムの部品はウィンドウの外観に従うため、
  /// ルートで外観をダークにそろえる。`preferredColorScheme` はアプリの他のウィンドウやメニューの外観まで変えることがあるため使わず、
  /// これを付けたビューが入っているウィンドウだけを `.darkAqua` にする（#306）。
  /// システムの外観に追従させることにしたら、ここだけを変える
  func utterWindowRoot() -> some View {
    environment(\.colorScheme, .dark)
      .background(UtterTheme.windowSurface)
      .background(DarkWindowAppearance())
  }

  /// 本体ウィンドウに翻訳の画面を出すときのルートに付ける。翻訳の画面の色はシステムの外観に従うため（TRN-14）、
  /// `utterWindowRoot()` でダークにしたウィンドウの外観をシステムの外観に戻す。ほかの画面へ移ると、そちらのルートがダークに戻す
  func utterSystemAppearanceWindowRoot() -> some View {
    background(SystemWindowAppearance())
  }
}

/// 入っているウィンドウの外観をシステムの外観に戻す（TRN-14）
private struct SystemWindowAppearance: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView { SystemAppearanceView() }
  func updateNSView(_ nsView: NSView, context: Context) {}

  private final class SystemAppearanceView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.appearance = nil
    }
  }
}

/// 入っているウィンドウの外観だけをダークにする（#306）。他のウィンドウ・メニュー・HUD には影響しない
private struct DarkWindowAppearance: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView { DarkAppearanceView() }
  func updateNSView(_ nsView: NSView, context: Context) {}

  private final class DarkAppearanceView: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.appearance = NSAppearance(named: .darkAqua)
    }
  }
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

/// 設定の行（#305）。左に名前と補足、右に操作部品（`accessory`）を置く。
/// VoiceOver では名前と補足を1つにまとめて読み、操作部品は別の要素として残す。
/// 値を出すだけの行は `init(title:detail:value:)` を使う（名前と値を1つの要素として読む）。
/// `.disabled` を掛けると、名前と補足も淡くなる
struct UtterSettingRow<Accessory: View>: View {
  let title: String
  var detail: String?
  @ViewBuilder let accessory: Accessory

  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    HStack(alignment: .center, spacing: UtterSpacing.medium) {
      UtterRowLabel(title: title, detail: detail)
      Spacer(minLength: UtterSpacing.small)
      accessory
        .foregroundStyle(UtterTheme.windowSecondaryText)
    }
    .frame(minHeight: UtterMetrics.rowMinHeight)
    .padding(.vertical, UtterSpacing.extraSmall)
    .opacity(isEnabled ? 1 : 0.5)
  }
}

extension UtterSettingRow where Accessory == EmptyView {
  /// 操作部品のない行
  init(title: String, detail: String? = nil) {
    self.init(title: title, detail: detail) { EmptyView() }
  }
}

/// 値を出すだけの設定の行（#305）。VoiceOver では「名前、値」と1つの要素で読み、補足はヒントにする
struct UtterValueRow: View {
  let title: String
  var detail: String?
  let value: String

  var body: some View {
    UtterSettingRow(title: title, detail: detail) {
      Text(value)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityValue(value)
    .accessibilityHint(detail ?? "")
  }
}

/// オン・オフの行（#305）。`Toggle` を使い、行の名前をスイッチのラベルにする（VoiceOver ではスイッチとして名前・状態を読み、補足はヒントにする）。
/// オン・オフは色だけでなく、スイッチのつまみの位置でも分かる。`.disabled` を掛けると、名前と補足も淡くなる
struct UtterToggleRow: View {
  let title: String
  var detail: String?
  @Binding var isOn: Bool

  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Toggle(isOn: $isOn) {
      UtterRowLabel(title: title, detail: detail)
    }
    .toggleStyle(.switch)
    .tint(UtterTheme.windowAccent)
    .frame(minHeight: UtterMetrics.rowMinHeight)
    .padding(.vertical, UtterSpacing.extraSmall)
    .opacity(isEnabled ? 1 : 0.5)
    .accessibilityLabel(title)
    .accessibilityHint(detail ?? "")
  }
}

/// 行の名前と補足
private struct UtterRowLabel: View {
  let title: String
  let detail: String?

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.hairline) {
      Text(title)
        .font(UtterTypography.rowTitle)
        .foregroundStyle(UtterTheme.windowText)
        .fixedSize(horizontal: false, vertical: true)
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
      UtterValueRow(title: "大きさ", detail: "小・中・大から選びます", value: "中")
      UtterCardDivider()
      UtterSettingRow(title: "選んでいるペット") {
        Text("ねこ")
          .padding(.horizontal, UtterSpacing.small)
          .padding(.vertical, UtterSpacing.hairline)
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
  .utterWindowRoot()
}

#Preview("無効な行") {
  @Previewable @State var isOn = false
  VStack(alignment: .leading, spacing: UtterSpacing.large) {
    UtterSectionHeader(title: "画面の隅のペット")
    UtterCard {
      UtterToggleRow(title: "録音中と処理中だけ表示", detail: "ペットが無効なときは選べません", isOn: $isOn)
        .disabled(true)
      UtterCardDivider()
      UtterValueRow(title: "置く場所", value: "画面の隅")
    }
    Text("色を指定しない文字")
  }
  .padding(UtterSpacing.extraLarge)
  .frame(width: 520)
  .utterWindowRoot()
}
