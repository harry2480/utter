import SwiftUI
import UtterCore
import UtteriOSKit

/// 手で直す結果（キーボードの「手で直す」から開かれたとき, iOS-05）
struct EditingResult: Identifiable {
  let sessionID: SessionID
  var id: UUID { sessionID.rawValue }
}

/// 挿入前の結果を、本体アプリで手で直す画面（iOS-05）。
///
/// キーボード拡張の中では iOS の日本語入力を使えないため、本体アプリで標準のキーボードを使って直す。
/// 保存すると、直した本文を新しい結果として保存し、直す前の結果が残っていれば消す。直している間にキーボードで
/// 直す前の結果を消していても、直した本文は保存する。元のアプリに戻ったときにキーボードが自動で入れるのは、
/// 自動で入れる要求を書けたときだけで、それ以外は utter キーボードの確かめる画面から入れてもらう。
/// 本文は画面に出すだけで、ログ・記録には出さない。
struct ResultEditView: View {
  let model: RecordingSessionModel
  let sessionID: SessionID
  /// 元のアプリに戻るとキーボードが自動で入れられるか（App Group を使えるとき）。保存する前の案内に使う
  let insertsOnReturn: Bool
  /// 保存できたときに呼ぶ。置き換えた結果を渡し、元のアプリに戻ったときにキーボードが自動で入れる要求を書けたかを返す
  /// （直す前の結果がすでに入っている・入れている・確かめる必要があるなどで書かなかったときも `false`）
  let onSaved: (ResultReplacement) async -> Bool

  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var phase = Phase.loading
  /// 保存した後、元のアプリに戻るとキーボードが自動で入れるか
  @State private var insertsAfterSaving = false
  @FocusState private var focused: Bool

  private enum Phase {
    case loading
    case editing
    /// 挿入を待っている結果がない（挿入済み・消された・見つからない）
    case missing
    case saving
    case saved
    case failed
  }

  var body: some View {
    NavigationStack {
      content
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.utterBackground)
        .navigationTitle("文章を直す")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            // 保存中に閉じると、閉じた画面から保存を終えて自動で入れる要求を書いてしまうため、保存中は閉じさせない
            Button(phase == .saved ? "閉じる" : "やめる") { dismiss() }
              .disabled(phase == .saving)
          }
          if phase == .editing || phase == .failed || phase == .saving {
            ToolbarItem(placement: .confirmationAction) {
              Button("保存") { Task { await save() } }
                .disabled(
                  phase == .saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
          }
        }
    }
    // 保存中はスワイプでも閉じさせない（失敗したら閉じられる）
    .interactiveDismissDisabled(phase == .saving)
    .task { await load() }
  }

  @ViewBuilder private var content: some View {
    switch phase {
    case .loading:
      ProgressView()
    case .editing, .saving, .failed:
      VStack(alignment: .leading, spacing: 8) {
        TextEditor(text: $text)
          .focused($focused)
          .scrollContentBackground(.hidden)
          .padding(8)
          .background(Color.utterCard, in: RoundedRectangle(cornerRadius: 12))
          .foregroundStyle(Color.utterText)
          // 保存するのは「保存」を押したときの本文のため、保存中は書き足せないようにする（失敗したら直せる）
          .disabled(phase == .saving)
        if phase == .failed {
          Text("保存できませんでした。もう一度「保存」を押してください。")
            .font(.footnote)
            .foregroundStyle(Color.utterWarningText)
        }
        Text(
          insertsOnReturn
            ? "保存して、画面の下端を右へスワイプして元のアプリに戻ると、直した文章が入ります。"
            : "保存したら元のアプリに戻り、utter キーボードから入れてください。"
        )
        .font(.footnote)
        .foregroundStyle(Color.utterSecondary)
      }
    case .missing:
      Text("直せる文章が見つかりませんでした（入れた・消されたなど）。")
        .foregroundStyle(Color.utterSecondary)
    case .saved:
      Text(
        insertsAfterSaving
          ? "直しました。画面の下端を右へスワイプして元のアプリに戻ると、直した文章が入ります（2分以内）。"
          : "直しました。元のアプリに戻り、utter キーボードから入れてください。"
      )
      .foregroundStyle(Color.utterText)
    }
  }

  private func load() async {
    guard let loaded = await model.editableText(of: sessionID) else {
      phase = .missing
      return
    }
    text = loaded
    phase = .editing
    focused = true
  }

  private func save() async {
    phase = .saving
    guard let saved = await model.replaceResult(sessionID, with: text) else {
      phase = .failed
      return
    }
    insertsAfterSaving = await onSaved(saved)
    phase = .saved
    focused = false
  }
}
