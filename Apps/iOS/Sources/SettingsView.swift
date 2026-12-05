import SwiftUI
import UtterAI
import UtterPersistence
import UtteriOSKit

/// 「設定」のタブ（iOS-10, #298）。キーボード・整形（Claude）・音声認識・その他の4つのグループにまとめる。
///
/// キーボードの録音の設定（止めたら・待機を終えるまで・閉じても録音を続ける）と入力履歴、整形の API キー・送信の同意・
/// モデルと月の予算・円での表示、音声認識の認識モデル、準備のやり直しと署名の期限を置く
struct SettingsView: View {
  let refinementSettings: RefinementSettingsModel
  let consentSettings: ConsentSettingsModel
  let claudeAPIKeySettings: APIKeySettingsModel
  let speechEngine: SpeechEngineSelection
  /// 取得できるモデルがあるエンジンのときだけ
  let speechModel: SpeechModelSettingsModel?
  /// 入力履歴（iOS-HIST-01・03）
  let history: MainAppInputHistory
  /// キーボードの文字入力の設定（iOS-IME-04・07）
  let keyboardInput: KeyboardInputSettingsModel
  /// キーボードのカスタムタブと着せ替え（iOS-IME-06）
  let keyboardCustomization: KeyboardCustomizationModel
  /// キーボードの待機セッション。App Group を設定したときだけ
  let standby: StandbyDriver?
  /// 本体アプリで録音中（または認識中）か
  let isRecording: Bool
  /// 個人署名の期限。読めなければ `nil`
  let signingExpiry: SigningExpiry?
  /// 準備の画面を開き直す
  let restartSetup: () -> Void

  var body: some View {
    NavigationStack {
      List {
        Section {
          if let standby {
            StandbySection(driver: standby, isRecording: isRecording, part: .settings)
              .listRowInsets(EdgeInsets())
              .listRowBackground(Color.clear)
          }
          NavigationLink("文字入力（入力方式・ライブ変換・学習）") {
            KeyboardInputSettingsView(model: keyboardInput)
          }
          NavigationLink("カスタムタブ") {
            CustomTabListView(model: keyboardCustomization)
          }
          NavigationLink("着せ替え") {
            KeyboardThemeListView(model: keyboardCustomization)
          }
          NavigationLink("履歴を残す") {
            InputHistoryView(history: history)
          }
        } header: {
          Text("キーボード")
        }
        Section {
          NavigationLink("API キー") {
            ClaudeAPIKeySettingsView(model: claudeAPIKeySettings)
          }
          NavigationLink("送信の同意") {
            ConsentSettingsView(model: consentSettings)
          }
          NavigationLink("モデル・月の予算・単価表") {
            RefinementSettingsView(model: refinementSettings)
          }
          NavigationLink("円での表示") {
            YenDisplaySettingsView()
          }
        } header: {
          Text("整形（Claude）")
        } footer: {
          Text(
            "整形は Claude だけで行います。Claude への送信に同意し、API キーを保存すると使えます。月次予算は任意で、設定したときは単価表も必要になり、上限を超えないときだけ送ります。"
          )
        }
        Section("音声認識") {
          NavigationLink("認識モデル") {
            SpeechSettingsView(engine: speechEngine, model: speechModel)
          }
        }
        Section("その他") {
          Button("準備をやり直す", action: restartSetup)
          if let signingExpiry {
            LabeledContent("署名の期限", value: Self.signingLabel(signingExpiry.status(at: Date())))
          }
        }
      }
      .utterListStyle()
      .navigationTitle("設定")
    }
  }

  private static func signingLabel(_ status: SigningExpiryStatus) -> String {
    switch status {
    case .remaining(let days): "あと \(days) 日"
    case .lessThanOneDay: "1日を切りました"
    case .expired: "過ぎました"
    }
  }
}

/// 円での表示（#298）。推定費用をドルと円で並べて出す。円は表示のための換算で、予算の判定と記録はドルのまま（AI-04・AI-05 の例外）
struct YenDisplaySettingsView: View {
  @State private var enabled = false
  @State private var rateText = ""
  @State private var issue: String?
  @State private var loaded = false

  var body: some View {
    Form {
      Section {
        Toggle("円も並べて表示", isOn: $enabled)
          .tint(Color.utterAccent)
        HStack {
          Text("1 ドル =")
          TextField("150", text: $rateText)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
          Text("円")
        }
        if let issue {
          Text(issue).foregroundStyle(.red)
        }
      } footer: {
        Text("円は表示のための換算です。予算の判定と記録はドルで行います。レートは自分で決めます（自動では更新しません）。")
      }
    }
    .navigationTitle("円での表示")
    .onAppear {
      let settings = AppSettingsStore(defaults: .standard).load()
      enabled = settings.yenDisplayEnabled
      rateText = settings.yenPerDollar.map { "\($0)" } ?? ""
      loaded = true
    }
    .onDisappear(perform: save)
    .onChange(of: enabled) { if loaded { save() } }
    // 入力のたびに確かめて保存する。正しくないレートは画面を離れる前にその場で知らせる
    .onChange(of: rateText) { if loaded { save() } }
  }

  /// 最新の設定に円での表示だけを書き込む（ほかの画面で変えた項目を上書きしない）。
  /// レートが正しくなければレートは書かず（保存済みの値を残す）、オン・オフだけを保存して、直すよう出す
  private func save() {
    let store = AppSettingsStore(defaults: .standard)
    var settings = store.load()
    settings.yenDisplayEnabled = enabled
    let trimmed = rateText.trimmingCharacters(in: .whitespaces)
    var rateIssue: String?
    if trimmed.isEmpty {
      settings.yenPerDollar = nil
    } else if trimmed.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil,
      let rate = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")), rate > 0
    {
      settings.yenPerDollar = rate
    } else {
      rateIssue = "レートは 0 より大きい数で入力してください。"
    }
    issue =
      rateIssue
      ?? (enabled && settings.yenPerDollar == nil ? "レートを入力すると、円を並べて表示します。" : nil)
    do {
      try store.save(settings)
    } catch {
      issue = "保存できませんでした。"
    }
  }
}
