import SwiftUI

/// 本体ウィンドウの「翻訳」の画面（TRN-14）。
///
/// 翻訳は別のウィンドウ（翻訳ウィンドウ）で行うため、ここは案内と、翻訳ウィンドウを開くボタンだけを置く
/// （サイドバーで選んだだけでは開かない。開いた窓が本体ウィンドウの上に重なって驚かせないため）。
/// ここから開いた翻訳ウィンドウは翻訳のない空の状態で、下の入力欄に打って訳せる（選択は読まない）。
/// 翻訳をオフにしている間は、開くボタンの代わりに設定への案内を出す
struct TranslationEntryScreen: View {
  /// 翻訳を使う設定か。画面を出すたびに保存済みの設定を読む
  let isEnabled: () -> Bool
  /// 翻訳ウィンドウを開く
  let openWindow: () -> Void
  /// 設定の「翻訳」タブを出す
  let openSettings: () -> Void

  @State private var state = TranslationEntryState(isEnabled: false)

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterCard {
        UtterSettingRow(title: "翻訳ウィンドウ", detail: state.message) {
          if state.canOpenWindow {
            Button("翻訳ウィンドウを開く", action: openWindow)
              .keyboardShortcut(.defaultAction)
          } else {
            Button("設定で開く", action: openSettings)
          }
        }
      }
      Text("打った文の訳と、履歴から開き直した訳は、コピーして使います。他のアプリで選んだ文は、訳案で入力欄を置き換えられます。")
        .font(UtterTypography.caption)
        .foregroundStyle(UtterTheme.windowSecondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .onAppear { state = TranslationEntryState(isEnabled: isEnabled()) }
  }
}
