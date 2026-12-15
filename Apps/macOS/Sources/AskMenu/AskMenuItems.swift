import SwiftUI

/// メニューの気軽に聞く（2.9節, ASK-01, #446）の状態と「聞くパネルを閉じる」。
///
/// 聞くはショートカットからだけ開く（メニューを開くと前面のアプリの入力欄のフォーカスが外れ、前面を判定できない・
/// 挿入先を記録できないため）。機能をオフ（既定）にしている・ショートカットが未割り当ての間は状態の行を出さない。
/// `Sources/Ask` はテスト・バンドル `UtterMacTests` にソースごと含めるため、画面の部品はここに分ける。
struct AskMenuItems: View {
  @Environment(AppComposition.self) private var composition

  var body: some View {
    let ask = composition.ask
    if let text = composition.askShortcut.statusText {
      Text(text)
    }
    if ask.isOpen {
      Button("聞くパネルを閉じる") {
        closeMenuBarPanel()
        ask.coordinator.close()
      }
    }
  }
}
