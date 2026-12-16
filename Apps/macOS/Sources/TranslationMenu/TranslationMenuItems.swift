import SwiftUI

/// メニューの翻訳（2.8節, #441）の状態と、「翻訳ウィンドウを閉じる」「直前の翻訳を元に戻す」。
///
/// 翻訳はショートカットからだけ始める（メニューを開くと入力欄のフォーカスが外れ、選択範囲を読めないため）。
/// 翻訳をオフ（既定）にしている・ショートカットが未割り当ての間は状態の行を出さない。
/// `Sources/Translation` はテスト・バンドル `UtterMacTests` にソースごと含めるため、画面の部品はここに分ける。
struct TranslationMenuItems: View {
  @Environment(AppComposition.self) private var composition

  var body: some View {
    let translation = composition.translation
    if let text = composition.translationShortcut.statusText {
      Text(text)
    }
    if translation.isOpen {
      Button("翻訳ウィンドウを閉じる") {
        closeMenuBarPanel()
        translation.coordinator.close()
      }
    }
    if translation.canUndo {
      Button("直前の翻訳を元に戻す") {
        closeMenuBarPanel()
        Task { await translation.undo() }
      }
      // パネルを開いている間・録音や Edit Mode の途中は、入力欄への書き込みが重ならないよう押せなくする
      .disabled(translation.isOpen || composition.session.phase != .idle)
    }
  }
}
