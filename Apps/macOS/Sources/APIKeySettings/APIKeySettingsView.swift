import Security
import SwiftUI
import UtterAI

// API キーの欄（AC-12）。Claude（整形・Edit Mode）は設定画面の「整形の実行先と費用」タブに、
// OpenAI（クラウド STT, #188 と ChatGPT の OpenAI API キー方式の整形, #58 で共用）は「認識モデルと省電力」タブと、
// 「整形の実行先と費用」タブで OpenAI API キー方式を選んだときに置く。状態と操作はキーごとの `APIKeySettingsModel` が持つ。
//
// - 入力欄は `SecureField`（伏せ字。コピー・切り取り・ドラッグで取り出せない）
// - 保存済みのキーは再表示しない。値に依存しない伏せ字で保存済みであることだけを示す
// - パスワードの自動入力・保存の候補に出さないよう `textContentType` を指定しない
//   （パスワード管理に保存されると iCloud で同期されうるため）
// - 欄が消えたら（タブを移った・画面を閉じた）入力を消す。置く側で `fieldAppeared()` と `fieldDisappeared()` を呼ぶ
//   （同じキーの欄が2つ表示中なら、最後の欄が消えるまで入力を残す。#324 で2つの画面に出していた名残）
// - キーの保存・削除はこの欄のボタンですぐに行い、設定画面の下の「保存」とは別に扱う

/// キーごとの見出し・入力例・削除の説明
struct APIKeyLabels {
  let title: String
  let placeholder: String
  let deletionMessage: String

  static let claude = APIKeyLabels(
    title: "Claude API キー", placeholder: "sk-ant-…",
    deletionMessage: "削除すると Claude による整形と Edit Mode は使えなくなります。")
  static let openAI = APIKeyLabels(
    title: "OpenAI API キー（クラウド音声認識と ChatGPT の API キー方式で共用）", placeholder: "sk-…",
    deletionMessage: "削除するとクラウド音声認識と、ChatGPT（OpenAI API キー方式）による整形は使えなくなります。")
}

/// 1つのキーの状態・入力・保存・削除。見出し・カード・設定の行は設定のタブと同じ共通部品で出す（#336）
struct APIKeySection: View {
  @Bindable var model: APIKeySettingsModel
  let labels: APIKeyLabels
  @State private var isConfirmingDeletion = false

  var body: some View {
    SettingsCardSection(
      title: labels.title,
      footer: [
        "キーはこの Mac の Keychain にだけ保存し、iCloud で同期しません。保存したキーは表示しません。",
        "キーはこの欄の「保存」ですぐに保存します（画面の下の「保存」とは別です）。",
      ].joined(separator: "\n")
    ) {
      UtterSettingRow(title: "状態") {
        Text(statusText)
          .foregroundStyle(
            model.status == .saved ? UtterTheme.windowText : UtterTheme.windowSecondaryText)
      }
      UtterCardDivider()
      UtterSettingRow(title: "API キー") {
        SecureField("API キー", text: $model.input, prompt: Text(labels.placeholder))
          .labelsHidden()
          .autocorrectionDisabled()
          .onSubmit(save)
          .settingsField(width: 280)
      }
      // 結果の文言と削除・保存のボタンを1行に並べるため、共通の設定の行には載せない
      SettingsPlainRow {
        if let feedbackText {
          Text(feedbackText)
            .font(.callout)
            .foregroundStyle(isFailure ? Color.red : UtterTheme.windowSecondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        Button("削除…", role: .destructive) { isConfirmingDeletion = true }
          .disabled(!model.canDelete)
        Button("保存", action: save)
          .disabled(!model.canSave)
      }
    }
    .confirmationDialog(
      "\(labels.title)を削除しますか？", isPresented: $isConfirmingDeletion
    ) {
      Button("削除", role: .destructive) { model.delete() }
    } message: {
      Text(labels.deletionMessage)
    }
  }

  private func save() {
    guard model.canSave else { return }
    model.save()
  }

  private var statusText: String {
    switch model.status {
    case .saved: "保存済み（••••••••）"
    case .notSaved: "未設定"
    case .unavailable(let error): "確認できません（\(Self.describe(error))）"
    case nil: "確認中…"
    }
  }

  private var feedbackText: String? {
    switch model.feedback {
    case .saved: "保存しました。"
    case .deleted: "削除しました。"
    case .invalidInput(.empty): "API キーを入力してください。"
    case .invalidInput(.invalidCharacters):
      "API キーに使えない文字（空白・改行・全角文字など）が含まれています。"
    case .saveFailed(let error): "保存できませんでした（\(Self.describe(error))）。"
    case .deleteFailed(let error): "削除できませんでした（\(Self.describe(error))）。"
    case nil: nil
    }
  }

  private var isFailure: Bool {
    switch model.feedback {
    case .invalidInput, .saveFailed, .deleteFailed: true
    case .saved, .deleted, nil: false
    }
  }

  /// エラーの表示。キーの値は含まない
  private static func describe(_ error: APIKeyStoreError) -> String {
    switch error {
    case .operationFailed(let code) where code == errSecMissingEntitlement:
      "署名されたビルドで実行してください。Keychain エラー \(code)"
    case .operationFailed(let code) where code == errSecInteractionNotAllowed:
      "Mac のロックを解除してください。Keychain エラー \(code)"
    case .operationFailed(let code):
      "Keychain エラー \(code)"
    case .invalidStoredData:
      "保存されている値を読めません。保存し直してください"
    }
  }
}
