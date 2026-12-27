import SwiftUI
import UtterAI
import UtterPersistence
import UtteriOSKit

/// 「設定」のタブ（iOS-10, #298）。キーボード・整形（Claude）・音声認識・その他の4つのグループにまとめる。
///
/// キーボードの録音の設定（文章の入れ方・待機を終えるまで・閉じても録音を続ける）と入力履歴、整形の API キー・送信の同意・
/// モデルと月の予算・円での表示、音声認識の認識モデル、準備のやり直しと署名の期限を置く。
/// 上の検索欄で、項目の名前とその先の画面にある設定の名前から探せる（項目と検索の対象の語は `SettingsItem`）
struct SettingsView: View {
  let refinementSettings: RefinementSettingsModel
  /// 使用量と費用の統計（#297。iOS-12 で設定の中へ移した）
  let usageStatistics: UsageStatisticsModel
  /// 使用量の、音声入力の文字数の推移と過去30日の合計（#298）
  let dailyCharacterCounts: DailyCharacterCountsModel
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
  /// 翻訳のタブの状態（iTRN-16。翻訳の設定は同じ値を読み書きする）
  let translation: TranslationScreenModel
  /// 共有から翻訳を使えるか（iTRN-15）
  let translationSharingAvailable: Bool
  /// 準備の画面を開き直す
  let restartSetup: () -> Void

  @State private var query = ""

  var body: some View {
    NavigationStack {
      List {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
          groupedRows
        } else {
          searchResults
        }
      }
      .utterListStyle()
      .navigationTitle("設定")
      .searchable(text: $query, prompt: "設定を検索")
    }
  }

  /// 検索していないときの、グループに分けた一覧
  @ViewBuilder
  private var groupedRows: some View {
    Section {
      rows(of: .usage)
    }
    Section {
      rows(of: .keyboard)
    } header: {
      Text(SettingsGroup.keyboard.title)
    }
    Section {
      rows(of: .refinement)
    } header: {
      Text(SettingsGroup.refinement.title)
    } footer: {
      Text(
        "文章を整えるのは Claude だけで行います。Claude への送信に同意し、API キーを保存すると使えます。月次予算は任意で、設定したときは単価表も必要になり、上限を超えないときだけ送ります。"
      )
    }
    Section(SettingsGroup.translation.title) {
      rows(of: .translation)
    }
    Section(SettingsGroup.speech.title) {
      rows(of: .speech)
    }
    Section(SettingsGroup.other.title) {
      rows(of: .other)
    }
  }

  private func rows(of group: SettingsGroup) -> some View {
    ForEach(group.items, id: \.self) { row($0) }
  }

  /// 検索の語に合う項目。出せない項目（待機・署名の期限がないとき）は除く
  @ViewBuilder
  private var searchResults: some View {
    let availability = SettingsSearchAvailability(
      keyboardHistory: history.offersKeyboardHistory, speechModel: speechModel != nil)
    let items = SettingsItem.searchEntries(availability).matching(query).map(\.id).filter(
      isAvailable)
    if items.isEmpty {
      ContentUnavailableView.search(text: query)
        .listRowBackground(Color.clear)
    } else {
      Section("検索結果") {
        ForEach(items, id: \.self) { row($0, showsCardHeading: true) }
      }
    }
  }

  private func isAvailable(_ item: SettingsItem) -> Bool {
    switch item {
    case .standby: standby != nil
    case .signing: signingExpiry != nil
    default: true
    }
  }

  /// 項目の行。`showsCardHeading` は検索の結果で使い、見出しのないカード（待機の設定）に項目の名前を添える
  /// （グループの一覧ではグループの見出しがあるため添えない）
  @ViewBuilder
  private func row(_ item: SettingsItem, showsCardHeading: Bool = false) -> some View {
    switch item {
    case .usage:
      NavigationLink(item.title) {
        UsageStatisticsView(
          statistics: usageStatistics, dailyCharacterCounts: dailyCharacterCounts,
          refinementSettings: refinementSettings)
      }
    case .standby:
      if let standby {
        VStack(alignment: .leading, spacing: 6) {
          if showsCardHeading {
            UtterSectionLabel(item.title)
              .padding(.horizontal, 4)
          }
          StandbySection(driver: standby, isRecording: isRecording, part: .settings)
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }
    case .keyboardInput:
      NavigationLink(item.title) {
        KeyboardInputSettingsView(model: keyboardInput)
      }
    case .customTab:
      NavigationLink(item.title) {
        CustomTabListView(model: keyboardCustomization)
      }
    case .theme:
      NavigationLink(item.title) {
        KeyboardThemeListView(model: keyboardCustomization)
      }
    case .history:
      NavigationLink(item.title) {
        InputHistoryView(history: history)
      }
    case .apiKey:
      NavigationLink(item.title) {
        ClaudeAPIKeySettingsView(model: claudeAPIKeySettings)
      }
    case .consent:
      NavigationLink(item.title) {
        ConsentSettingsView(model: consentSettings)
      }
    case .refinement:
      NavigationLink(item.title) {
        RefinementSettingsView(model: refinementSettings)
      }
    case .yen:
      NavigationLink(item.title) {
        YenDisplaySettingsView()
      }
    case .translation:
      NavigationLink(item.title) {
        TranslationSettingsView(
          model: translation, consentSettings: consentSettings,
          sharingAvailable: translationSharingAvailable)
      }
    case .speech:
      NavigationLink(item.title) {
        SpeechSettingsView(engine: speechEngine, model: speechModel)
      }
    case .restartSetup:
      Button(item.title, action: restartSetup)
    case .signing:
      if let signingExpiry {
        LabeledContent(item.title, value: Self.signingLabel(signingExpiry.status(at: Date())))
      }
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
