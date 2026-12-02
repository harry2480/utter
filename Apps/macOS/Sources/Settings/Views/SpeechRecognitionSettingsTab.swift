import SwiftUI
import UtterAI
import UtterPersistence
import UtterSpeech

/// 設定画面の「認識モデルと省電力」タブ。ローカルのエンジンとクラウド STT の選択、使っているローカルのエンジン、
/// モデルの取得状態・取得と削除の操作、モデルの保持モード（6章）、OpenAI API キーを出す（4章, PERM-03, #188, #199）。
///
/// ローカルのエンジンはビルド設定（Config/Local.xcconfig の `UTTER_MAC_STT_ENGINE`）で選び、この画面では変えない。
/// クラウド STT（MVP 外）は既定で無効で、ここで選んで「保存」すると次のセッションから使う。選んでも、同意の画面での
/// 音声の送信への同意・OpenAI API キー・月次予算と単価表がそろわなければ送らない（AC-06, AI-04）。
/// モデルは「モデルを取得」ボタンを押したときだけ取得する。タブを開いただけでは状態を確かめるだけで、ネットワークを使わない。
/// 削除は公開 API ではアプリからすぐにはできないため、予約を解除して macOS の削除に任せ、そのことを画面に書く。
/// 見出し・カード・設定の行・トグルの行は本体ウィンドウの共通部品で出す（#336）。
struct SpeechRecognitionSettingsTab: View {
  /// 設定画面の入力。クラウド STT を使うかを持つ
  @Bindable var settings: SettingsModel
  /// 使っているエンジン。未選択なら `nil`（`AppComposition.selectedEngine()`）
  let engine: STTEngineKind?
  /// モデルの取得状態。OS が管理するモデルを使うエンジンを選んでいるときだけ（`STTEngineSetting.makeModelAssets`）
  let model: SpeechModelSettingsModel?
  /// OpenAI API キー（クラウド STT）。この欄で Keychain にすぐ保存し、下の「保存」とは別に扱う（AC-12）
  let openAIAPIKey: APIKeySettingsModel

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(
        title: "認識の場所",
        footer: [
          "クラウド音声認識は、録音した音声を OpenAI へ送って認識します（MVP 外）。",
          "送るには、同意の画面の「クラウド音声認識」への同意（整形とは別）と、このタブの下の OpenAI API キーが要ります。",
          "「整形の実行先と費用」タブの月次予算と、単価表のモデル \(CloudSpeechRecognitionPipeline.model) の単価も要ります。",
          "そろわなければ送らず、HUD に理由を出します。変更は次の録音から使います。",
        ].joined(separator: "\n")
      ) {
        UtterSettingRow(title: "使う音声認識") {
          Picker("使う音声認識", selection: $settings.form.cloudSpeechRecognitionEnabled) {
            Text("ローカルのエンジン（Mac の中で認識）").tag(false)
            Text("クラウド音声認識（OpenAI）").tag(true)
          }
          .labelsHidden()
          .fixedSize()
        }
      }
      SettingsCardSection(title: "ローカルの音声認識") {
        UtterValueRow(title: "エンジン", value: Self.label(of: engine))
        if engine == nil {
          SettingsCaption(
            [
              "未設定です。既定のエンジンは検証中のため決めていません（音声入力は使えません）。",
              "Config/Local.xcconfig の UTTER_MAC_STT_ENGINE で選び、ビルドし直してください。",
              "例: UTTER_MAC_STT_ENGINE = speechAnalyzer",
            ].joined(separator: "\n"))
        }
      }
      if let model {
        SpeechModelSection(model: model)
      }
      SettingsCardSection(title: "省電力（音声認識モデルの保持）") {
        UtterSettingRow(title: "保持モード") {
          Picker("保持モード", selection: $settings.form.modelRetentionMode) {
            ForEach(ModelRetentionModeSetting.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "高速モードでのモデル保持を許可する", isOn: $settings.form.performanceRetentionAllowed)
        if settings.form.notices.contains(.performanceRetentionNotAllowed) {
          NoticeText(notice: .performanceRetentionNotAllowed)
        }
      }
      APIKeySection(model: openAIAPIKey, labels: .openAI)
        .onAppear { openAIAPIKey.fieldAppeared() }
        .onDisappear { openAIAPIKey.fieldDisappeared() }
    }
  }

  private static func label(of engine: STTEngineKind?) -> String {
    switch engine {
    case nil: "未設定"
    case .speechAnalyzer: "SpeechAnalyzer（Mac の中で認識）"
    case .whisperKit: "WhisperKit"
    case .stub: "固定の結果（開発用）"
    }
  }
}

/// 音声認識モデルの取得状態と「モデルを取得」「モデルを削除」ボタン（PERM-03, #199）
private struct SpeechModelSection: View {
  let model: SpeechModelSettingsModel
  @State private var isConfirmingRelease = false

  var body: some View {
    SettingsCardSection(
      title: "音声認識モデル",
      footer: [
        "モデルは Apple のサーバーから macOS が取得し、この Mac に保存します。取得にはネットワークを使います。",
        "サイズと保存・削除は macOS が管理するため、取得の前には表示できません。",
        "macOS の公開 API では、アプリからモデルをすぐに削除できません。「モデルを削除」は utter の予約を解除し、削除を macOS に任せます。",
        "認識は Mac の中で行い、音声は Mac の外に送りません。",
      ].joined(separator: "\n")
    ) {
      UtterSettingRow(title: "状態") {
        HStack {
          Text(model.statusLabel)
          if model.isInstalling || model.isReleasing {
            ProgressView().controlSize(.small)
          }
          if model.canInstall {
            Button("モデルを取得") { Task { await model.install() } }
          }
          if model.canRelease {
            Button("モデルを削除…", role: .destructive) { isConfirmingRelease = true }
          }
        }
        .fixedSize()
      }
      if model.installFailed {
        SettingsErrorText("モデルを取得できませんでした。通信状態と空き容量を確かめて、もう一度お試しください。")
      }
      switch model.releaseResult {
      case .released:
        SettingsCaption("utter の予約を解除しました。ほかのアプリが使っていなければ、macOS が後で削除します。削除されるまでは音声認識に使えます。")
      case .notReserved:
        SettingsCaption("utter はこのモデルを予約していないため、utter からは削除できません。モデルは macOS が管理しています。")
      case nil:
        EmptyView()
      }
    }
    .confirmationDialog("音声認識モデルを削除しますか？", isPresented: $isConfirmingRelease) {
      Button("削除", role: .destructive) { Task { await model.releaseReservation() } }
    } message: {
      Text("utter の予約を解除します。ほかのアプリが使っていなければ macOS が後で削除し、削除後に音声入力するにはモデルを取得し直す必要があります。")
    }
    // OS が取得中の間は、終わった・失敗したことが分かるよう数秒おきに確かめ直す（ネットワークは使わない）。
    // 取得のボタンを押して取得中になったときにも始め直す。タブを離れる・設定画面を閉じると止まる
    .task(id: model.needsStatusPolling) {
      await model.refresh()
      while model.needsStatusPolling {
        try? await Task.sleep(for: .seconds(3))
        if Task.isCancelled { return }
        await model.refresh()
      }
    }
  }
}

extension SpeechModelSettingsModel {
  /// 取得の終わりを待って状態を確かめ直すか（取得の要求中か、OS が取得中）
  fileprivate var needsStatusPolling: Bool {
    availability == .downloading || isInstalling
  }

  fileprivate var statusLabel: String {
    if isInstalling { return "取得中" }
    switch availability {
    case nil: return "確認中"
    case .unsupported: return "この Mac・言語では使えません"
    case .notInstalled: return "未取得"
    case .downloading: return "取得中"
    case .installed: return "取得済み"
    }
  }
}
