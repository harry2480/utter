import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

/// 設定画面の「音声入力」タブ。録音のしかた・入れるタイミング（REC-01, REC-05〜07, AC-15）、音声を文字にする場所、
/// 使っているローカルのエンジン、モデルの取得状態・取得と削除の操作、モデルの保持モード（6章）、
/// OpenAI API キーを出す（4章, PERM-03, #188, #199）。
///
/// ローカルのエンジンはビルド設定（Config/Local.xcconfig の `UTTER_MAC_STT_ENGINE`）で選び、この画面では変えない。
/// クラウド STT（MVP 外）は既定で無効で、ここで選ぶと次のセッションから使う。選んでも、同意の画面での
/// 音声の送信への同意・OpenAI API キー・月次予算と単価表がそろわなければ送らない（AC-06, AI-04）。
/// モデルは「モデルを取得」ボタンを押したときだけ取得する。タブを開いただけでは状態を確かめるだけで、ネットワークを使わない。
/// 削除は公開 API ではアプリからすぐにはできないため、予約を解除して macOS の削除に任せ、そのことを画面に書く。
/// 見出し・カード・設定の行・トグルの行は本体ウィンドウの共通部品で出す（#336）。
struct VoiceInputSettingsTab: View {
  /// 設定画面の入力。クラウド STT を使うかを持つ
  @Bindable var settings: SettingsModel
  /// 使っているエンジン。未選択なら `nil`（`AppComposition.selectedEngine()`）
  let engine: STTEngineKind?
  /// モデルの取得状態。OS が管理するモデルを使うエンジンを選んでいるときだけ（`STTEngineSetting.makeModelAssets`）
  let model: SpeechModelSettingsModel?
  /// OpenAI API キー（クラウド STT）。この欄で Keychain にすぐ保存する（AC-12）
  let openAIAPIKey: APIKeySettingsModel

  /// 有効なシステムのショートカット（修飾キー単独の Push-to-talk を使えない理由を出すため, #404）。画面を開いたときに読む
  @State private var systemShortcuts: [ShortcutBinding] = []

  /// Realtime Direct の説明（2.2節, AC-15）。対応アプリは許可リスト（`RealtimeDirectAllowlist`）から出す
  static var realtimeDirectCaption: String {
    let apps = RealtimeDirectAllowlist.launchConfigured().apps.sorted()
    var supported = "対応を確かめたアプリはまだないため、今はどのアプリでも使えません。"
    if !apps.isEmpty {
      supported = "対応アプリ: \(apps.joined(separator: ", "))。"
    }
    return [
      "実験機能です。確定した認識結果を、整形せずに入力欄へ順に入力します。",
      supported,
      "対応していないアプリ・パスワード欄など・クラウド音声認識では自動で使わず、停止後にまとめて入力します。",
      "途中で入力欄が変わったら入力をやめ、全体をコピーできるようにします。",
    ].joined()
  }

  /// Esc でのキャンセルの説明（REC-01）。Esc の捕捉を使わないときは、その旨を足す（`ShortcutCoordinator.capabilities()`）
  static var escapeCaption: String {
    var lines = [
      "録音中・処理中に Esc を押すと、入力をキャンセルします。",
      "Esc はセッションの間だけ受け取り、ほかのアプリの Esc は妨げません。",
      "アクセシビリティの許可が必要です。許可がないときや Esc を受け取れないときは、メニューに理由を出し、Esc では止まりません。",
    ]
    if !ShortcutCoordinator.capabilities().supportsEscapeCapture {
      lines.append("Esc でのキャンセルは今は使えません（メニューの「キャンセル」は使えます）。")
    }
    return lines.joined()
  }

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "録音") {
        UtterSettingRow(title: "録音のしかた") {
          Picker("録音のしかた", selection: $settings.form.recordingTrigger) {
            ForEach(ShortcutTriggerMode.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        // 記録した後に操作方式を Push-to-talk に変えたときも、使えない理由を出す（#404）
        if let issue = settings.form.recordingTriggerIssue(systemShortcuts: systemShortcuts) {
          SettingsErrorText(issue.message)
        }
        UtterCardDivider()
        UtterSettingRow(
          title: "最大録音時間", detail: "1〜60 分。上限に達したら録音を止め、それまでの音声を入力します。"
        ) {
          HStack {
            SettingsTextField(
              model: settings, placeholder: "分", text: $settings.form.maxRecordingMinutes
            )
            .multilineTextAlignment(.trailing)
            .settingsField(width: 80)
            Text("分")
          }
        }
        IssueText(issues: settings.issues(in: [.maxRecordingDuration]))
        UtterCardDivider()
        UtterSettingRow(
          title: "入力感度",
          detail: "小さい声でも入力しやすくします。上げると周りの雑音も大きくなります。次の録音から変わります。"
        ) {
          Picker("入力感度", selection: $settings.form.inputSensitivity) {
            ForEach(InputSensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
      }
      SettingsCardSection(title: "文字を入れるタイミング") {
        UtterSettingRow(
          title: "入れ方",
          detail: settings.form.insertsWhileSpeaking ? Self.realtimeDirectCaption : nil
        ) {
          Picker("入れ方", selection: $settings.form.insertsWhileSpeaking) {
            Text("話し終えてから、まとめて入れる").tag(false)
            Text("話しながら入れる（実験中）").tag(true)
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "Esc でキャンセルする", detail: Self.escapeCaption,
          isOn: $settings.form.escapeCancelEnabled)
        UtterCardDivider()
        UtterSettingRow(
          title: "文字にしている途中でもう一度押したとき",
          detail: "録音中に押したときは、「録音のしかた」に従って録音を止めます。入力欄への入力が始まった後は取り消しません。"
        ) {
          Picker("文字にしている途中でもう一度押したとき", selection: $settings.form.pressWhileProcessing) {
            ForEach(ShortcutPressWhileProcessing.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
      }
      SettingsCardSection(
        title: "音声を文字にする場所",
        footer: [
          "クラウド音声認識は、録音した音声を OpenAI へ送って認識します（MVP 外）。",
          "送るには、同意の画面の「クラウド音声認識」への同意（整形とは別）と、このタブの下の OpenAI API キーが要ります。",
          "「整形の実行先と費用」タブで月次予算を入れたときは、単価表に \(CloudSpeechRecognitionPipeline.model) の単価があり、上限に収まるときだけ送ります。",
          "そろわなければ送らず、HUD に理由を出します。変更は次の録音から使います。",
        ].joined(separator: "\n")
      ) {
        UtterSettingRow(
          title: "場所",
          detail: settings.form.cloudSpeechRecognitionEnabled
            ? "録音した音声を OpenAI へ送ります。" : "録音した音声は、Mac の外へ送りません。"
        ) {
          Picker("場所", selection: $settings.form.cloudSpeechRecognitionEnabled) {
            Text("この Mac の中（無料）").tag(false)
            Text("OpenAI（料金がかかる）").tag(true)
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
      SettingsCardSection(title: "次の録音への備え") {
        UtterSettingRow(title: "音声認識モデル", detail: "使ったあとも読み込んだままにしておくかどうかです。") {
          Picker("次の録音への備え", selection: $settings.form.modelRetentionMode) {
            ForEach(ModelRetentionModeSetting.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        if settings.form.modelRetentionMode == .performance {
          UtterCardDivider()
          UtterToggleRow(
            title: "メモリを多く使うことを許可する", isOn: $settings.form.performanceRetentionAllowed)
        }
        if settings.form.notices.contains(.performanceRetentionNotAllowed) {
          NoticeText(notice: .performanceRetentionNotAllowed)
        }
      }
      APIKeySection(model: openAIAPIKey, labels: .openAI)
        .onAppear { openAIAPIKey.fieldAppeared() }
        .onDisappear { openAIAPIKey.fieldDisappeared() }
    }
    .onAppear { systemShortcuts = SystemShortcuts.loadEnabledBindings() }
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
