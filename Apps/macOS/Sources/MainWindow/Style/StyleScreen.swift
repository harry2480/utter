import SwiftUI
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「スタイル」画面（CTX-01, #316）。
///
/// 前面のアプリの区分（チャット・メール・コード・ターミナル・文書）ごとに、文体の名前と書き方の例を見せ、オン/オフを切り替える。
/// アプリ・サイトごとの上書きは設定画面の「アプリ別の設定」にあり、ここからはそこへ案内するだけにする（同じ項目を2か所に置かない）
struct StyleScreen: View {
  let model: StyleScreenModel
  let settingsNavigation: SettingsNavigation

  @Environment(\.openSettings) private var openSettings

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(
          title: "アプリに合わせた文体",
          subtitle: "録音を始めたときに前面にあるアプリに合わせて、整形の文体を選びます。オフにした区分のアプリでは文体を変えません（標準）")
        if model.saveFailed {
          Text("設定を保存できませんでした。もう一度変えてください")
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowWarning)
            .padding(UtterSpacing.small)
            .background(
              UtterTheme.windowWarningFill,
              in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
        }
        ForEach(AppStyleGroup.allCases, id: \.self) { group in
          StyleGroupCard(
            group: group,
            isOn: Binding(
              get: { model.state.isEnabled(group) },
              set: { model.setEnabled($0, for: group) }))
        }
        Text("例は書き方の違いの目安です。実際の結果は、整形の実行先や話した内容によって変わります")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "アプリ・サイトごとの指定")
        UtterCard {
          UtterSettingRow(
            title: "アプリ別・サイト別の上書き",
            detail: "特定のアプリやサイトだけ文体を変えるときは、設定の「アプリ別の設定」で指定します。上書きは、この画面のオン/オフより優先します"
          ) {
            Button("設定で開く") {
              settingsNavigation.show(.apps)
              bringToFront()
              openSettings()
            }
          }
        }
      }
    }
    .onAppear { model.reload() }
  }
}

/// 区分ごとのカード。名前・入るアプリの例・文体の名前と説明・オン/オフのスイッチと、書き方の例
private struct StyleGroupCard: View {
  let group: AppStyleGroup
  @Binding var isOn: Bool

  var body: some View {
    let style = group.style
    let example = group.example
    UtterCard {
      UtterToggleRow(title: group.displayName, detail: group.appExamples, isOn: $isOn)
      UtterCardDivider()
      VStack(alignment: .leading, spacing: UtterSpacing.small) {
        HStack(alignment: .firstTextBaseline, spacing: UtterSpacing.small) {
          Text("文体：\(style.styleName)")
            .font(UtterTypography.rowTitle.weight(.semibold))
            .foregroundStyle(UtterTheme.windowText)
          Text(style.styleSummary)
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        StyleExample(spoken: example.spoken, written: example.written)
      }
      .padding(.vertical, UtterSpacing.small)
      // オフのときは文体を変えないため、例を淡くする（文字でも「オフ」と分かるよう、スイッチの状態を残す）
      .opacity(isOn ? 1 : 0.5)
    }
  }
}

/// 書き方の例。話した言葉と、整形した後の目安を並べる
private struct StyleExample: View {
  let spoken: String
  let written: String

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.extraSmall) {
      line(label: "話した言葉", text: spoken)
      line(label: "整形した後", text: written)
    }
    .padding(UtterSpacing.small)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      UtterTheme.windowRaised,
      in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
  }

  private func line(label: String, text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: UtterSpacing.small) {
      Text(label)
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
        .frame(width: 72, alignment: .leading)
      Text(text)
        .font(UtterTypography.rowTitle)
        .foregroundStyle(UtterTheme.windowText)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
  }
}
