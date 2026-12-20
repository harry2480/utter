import SwiftUI

/// 本体ウィンドウの「翻訳」の画面（TRN-14）。
///
/// 翻訳を使う設定なら、本体ウィンドウの中をサイドバーごと翻訳の画面にするため（`TranslationMainWindowScreen`）、
/// ここは翻訳をオフにしている間の設定への案内と、設定でオンにした直後に翻訳の画面を出すボタンだけを置く
struct TranslationEntryScreen: View {
  /// 翻訳を使う設定か。画面を出すたびに保存済みの設定を読む
  let isEnabled: () -> Bool
  /// 翻訳の画面を出す（保存済みの設定を読み直させる）
  let openWindow: () -> Void
  /// 設定の「翻訳」タブを出す
  let openSettings: () -> Void

  @State private var state = TranslationEntryState(isEnabled: false)

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterCard {
        UtterSettingRow(title: "翻訳", detail: state.message) {
          if state.canOpenWindow {
            Button("翻訳を開く", action: openWindow)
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
