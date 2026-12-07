import SwiftUI

/// メニューの Edit Mode（AC-14）の状態と、「Edit をキャンセル」「直前の Edit を元に戻す」。
///
/// Edit はショートカットからだけ始める（選択範囲のある入力欄のフォーカスを保つため）。ショートカットが未割り当て（既定）の間は
/// 何も出さない（メニューを細くする。割り当ては設定画面で行う）。`Sources/EditMode` はテスト・バンドル `UtterMacTests` にソースごと含めるため、画面の部品はここに分ける。
struct EditModeMenuItems: View {
  @Environment(AppComposition.self) private var composition

  var body: some View {
    let editMode = composition.editMode
    // ショートカットを割り当てていなければ（既定）Edit Mode を使わないため、行を出さない。割り当て方は設定画面で案内する
    if composition.editModeShortcut.status != .unassigned {
      Text(composition.editModeShortcut.status.text)
    }
    if editMode.canCancel {
      Button("Edit をキャンセル") {
        editMode.cancel()
      }
    }
    if editMode.canUndo {
      Button("直前の Edit を元に戻す") {
        Task { await editMode.undo() }
      }
      .disabled(editMode.phase != .idle)
    }
  }
}
