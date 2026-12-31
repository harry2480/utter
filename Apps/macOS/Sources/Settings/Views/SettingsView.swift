import AppKit
import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech
import UtterText

/// 設定画面（AC-05, AC-12, AI-04, AI-05, AI-07, CTX-01, CTX-02, CTX-03, PERM-03, REC-01, REC-02, REC-05,
/// REC-06, 2.2節, 4章, 6章, 7章）。
///
/// 一般・音声入力・文章・アプリ別・翻訳・気軽に聞く・AIと料金・プライバシーの8つのタブに分ける。
/// 検証・保存・表示値は `SettingsModel` / `SettingsForm` / `CloudCostBridge` が持ち、ここは並べるだけにする。
/// 値を変えるとすぐに保存して反映する。問題のある項目は、直すまで前の値を使う（2.3節）。
/// API キー（AC-12）とサインイン（#50）は、それぞれの欄で Keychain にすぐ保存する。
/// 「ログイン時に開く」（WIN-06）も、押すとすぐにシステムへ登録・解除する。
struct SettingsView: View {
  private let models: SettingsModels
  @Bindable var model: SettingsModel
  /// 「AIと料金」タブの Claude API キーの状態。キーは Keychain にすぐ保存する（AC-12）
  let apiKeyModel: APIKeySettingsModel
  /// OpenAI API キーの状態。「AIと料金」タブに出す。クラウド STT（#188）と
  /// OpenAI API キー方式（#58）で同じキーを使う
  let openAIAPIKeyModel: APIKeySettingsModel
  /// 「AIと料金」タブの Sign in with ChatGPT（#50）の状態。サインインは Keychain にすぐ保存する
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// 「一般」タブの「ログイン時に開く」の状態（WIN-06）
  let launchAtLogin: LaunchAtLoginSettingsModel
  /// 「音声入力」タブに出すローカルのエンジン。ビルド設定で選び、この画面では変えない（未選択なら `nil`）。
  /// ローカルのエンジンとクラウド STT のどちらを使うかは、このタブで選ぶ（#188）
  let sttEngine: STTEngineKind?
  /// 「音声入力」タブのモデルの取得状態。モデルの取得・削除はタブのボタンからだけ行う（PERM-03）
  let speechModel: SpeechModelSettingsModel?
  /// 選んでいるタブ。本体ウィンドウの文体の画面から「アプリ別」を開くときにも使う（#316）
  let navigation: SettingsNavigation
  /// 「AIと料金」に出す使用量の統計（#297）
  let usageStatistics: UsageStatisticsModel
  /// 「文章」タブの「辞書を編集…」。本体ウィンドウの辞書画面に切り替える（#329）
  let openDictionary: () -> Void

  /// - Parameters:
  ///   - models: 設定の状態一式（`UtterApp` が1つ持つ）
  ///   - openDictionary: 本体ウィンドウの辞書画面に切り替える（#329）
  init(models: SettingsModels, openDictionary: @escaping () -> Void) {
    self.models = models
    model = models.model
    apiKeyModel = models.apiKeyModel
    openAIAPIKeyModel = models.openAIAPIKeyModel
    chatGPTAccount = models.chatGPTAccount
    launchAtLogin = models.launchAtLogin
    sttEngine = models.sttEngine
    speechModel = models.speechModel
    navigation = models.navigation
    usageStatistics = models.usageStatistics
    self.openDictionary = openDictionary
  }

  var body: some View {
    VStack(spacing: 0) {
      // 本体のサイドバーと二重にならないよう、タブは上部に横に並べる（#324）
      searchField
      topTabs
      Divider()
      if navigation.isSearching {
        SettingsSearchResults(items: foundItems, open: open)
      } else {
        detailArea
          .environment(\.settingsSection, navigation.section)
      }
      if model.saveFailed || !model.issues.isEmpty {
        Divider()
        SettingsFooter(model: model)
          .padding()
      }
    }
    .background(UtterTheme.pageBackground)
    .tint(UtterTheme.accent)
    // タブの中身は、もとの設定のウィンドウ（860 − 左の一覧 230）と同じ幅を下回らない（#324）
    .frame(minWidth: 630)
    .onAppear {
      // ほかに表示中の画面がなければ読み直す（閉じて開き直したら、問題があって保存していない入力を捨てる, #324）
      model.screenAppeared()
      // メニューで変えた文体・整形の実行先を、開いたままの画面にも反映する（#197）
      model.followStoreChanges()
      Task { await model.refreshCost() }
    }
    .onDisappear {
      model.screenDisappeared()
      navigation.screenDisappeared()
    }
    .onChange(of: model.costInputsVersion) {
      Task {
        // 内訳と今月の合計を同じ時点でそろえる（合計だけ新しいと「内訳に含まれない分」が多く出る）
        if navigation.selection == .ai { await usageStatistics.reload() }
        await model.refreshCost()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
      _ in model.saveImmediately()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
    ) { _ in model.applicationResignedActive() }
  }

  private var searchField: some View {
    TextField(
      "設定を探す", text: Binding(get: { navigation.searchText }, set: { navigation.searchText = $0 }),
      prompt: Text("設定を探す（例：ショートカット、履歴）")
    )
    .labelsHidden()
    .textFieldStyle(.roundedBorder)
    .onSubmit { if let first = foundItems.first { open(first) } }
    .onExitCommand { navigation.searchText = "" }
    .padding(.horizontal, 12)
    .padding(.top, 12)
  }

  private var foundItems: [SettingsSearchItem] {
    SettingsSearchItem.matching(navigation.searchText, hasSpeechModel: speechModel != nil)
  }

  /// 見つけた項目がある場所を開く
  private func open(_ item: SettingsSearchItem) {
    Task {
      await navigation.show(item) {
        // 料金と使用量は読み終えると背が伸びるため、下のまとまりへ送った位置がずれないよう、先に読んでおく
        guard item.tab == .ai else { return }
        if model.cost == .loading { await model.refreshCost() }
        if usageStatistics.state == .loading { await usageStatistics.reload() }
      }
    }
  }

  private var detailArea: some View {
    detail
      .scrollContentBackground(.hidden)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // 案内の行は状態が分かるまで何も出さないため、行ではなくここで読む
      .task(id: navigation.selection) { await models.refreshReadiness() }
  }

  /// 上部のタブ。名前を省略せずに出し、幅が足りなければ横にスクロールせず次の行へ折り返す
  private var topTabs: some View {
    WrappingTabsLayout(spacing: 4) {
      ForEach(SettingsTab.allCases, id: \.self) { tab in
        tabButton(tab)
          .fixedSize()
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// タブの切り替えのボタン。選んでいるタブは背景と太字で分かり、VoiceOver では「選択済み」と読む
  private func tabButton(_ tab: SettingsTab) -> some View {
    Button {
      navigation.show(tab)
    } label: {
      Label(tab.title, systemImage: tab.systemImage)
        .frame(minHeight: 32, alignment: .leading)
        .padding(.horizontal, 10)
        .background(
          isSelected(tab) ? Color.primary.opacity(0.1) : Color.clear,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fontWeight(isSelected(tab) ? .bold : .regular)
    .accessibilityAddTraits(isSelected(tab) ? .isSelected : [])
  }

  /// 探している間は、どのタブも選んでいない見た目にする
  private func isSelected(_ tab: SettingsTab) -> Bool {
    !navigation.isSearching && navigation.selection == tab
  }

  @ViewBuilder private var detail: some View {
    switch navigation.selection {
    case .general:
      GeneralSettingsTab(model: model, models: models, launchAtLogin: launchAtLogin)
    case .voiceInput:
      VoiceInputSettingsTab(
        settings: model, models: models, engine: sttEngine, model: speechModel)
    case .text:
      TextSettingsTab(
        model: model, models: models, openDictionary: openDictionary)
    case .translation:
      TranslationSettingsTab(model: model, models: models)
    case .ask:
      AskSettingsTab(model: model, models: models)
    case .apps:
      AppSpecificSettingsTab(model: model)
    case .ai:
      AISettingsTab(
        model: model, consent: models.consent, chatGPTAccount: chatGPTAccount,
        apiKey: apiKeyModel, openAIAPIKey: openAIAPIKeyModel, usageStatistics: usageStatistics,
        openPrivacy: { navigation.show(.privacy) })
    case .privacy:
      PrivacySettingsTab(model: model, navigation: navigation)
    }
  }
}

private struct SettingsFooter: View {
  let model: SettingsModel

  var body: some View {
    HStack {
      if model.saveFailed {
        Text("設定を保存できませんでした。").foregroundStyle(.red)
        Button("もう一度保存") { model.save() }
      } else {
        Text("直すまで前の値を使う項目が \(model.issues.count) 件あります。各タブの赤字を確認してください。")
          .foregroundStyle(.red)
      }
      Spacer()
    }
    .font(.callout)
  }
}

// MARK: - 一般

/// ショートカット4つ・録音表示・起動（REC-01, REC-03, WIN-06）
private struct GeneralSettingsTab: View {
  @Bindable var model: SettingsModel
  let models: SettingsModels
  let launchAtLogin: LaunchAtLoginSettingsModel

  static let shortcutCaption =
    "「記録」を押してから、使いたいキーを押します。録音以外の3つには、Fn（地球儀キー）と英字・数字の組み合わせも使えます（アクセシビリティの許可が要ります）。"

  /// 「話した言葉を表示する」の説明（AC-03）
  private var spokenWordsCaption: String {
    if model.form.insertsWhileSpeaking {
      return "「話しながら入れる」を選んでいる間は使えません。"
    }
    guard model.form.showsSpokenWords else { return "録音中は、波形と時間だけを出します。" }
    return model.form.cloudSpeechRecognitionEnabled
      ? "クラウド音声認識を使う間は、録音中に文字が届かないため出ません。" : "録音中の表示の下に、話した言葉を出します。"
  }

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "ショートカット", footer: Self.shortcutCaption) {
        RecordingShortcutRow(model: model, title: "録音")
        UtterCardDivider()
        RecordingShortcutRow(
          model: model, title: "声で編集（Edit Mode）", shortcut: \.editModeShortcut,
          issueKinds: [.editModeShortcut, .editModeShortcutSameAsRecording],
          acceptsModifierOnly: false,
          caption: "選んだ文を、声の指示で Claude が直します。送信の許可と API キーが要ります。")
        if model.form.editModeShortcut != nil {
          CloudReadinessRow(models: models, use: .editSelection, showsReady: false)
        }
        UtterCardDivider()
        RecordingShortcutRow(
          model: model, title: "翻訳", shortcut: \.translationShortcut,
          issueKinds: [.translationShortcut, .translationShortcutConflict],
          acceptsModifierOnly: false,
          caption: model.form.translationEnabled
            ? "選んだ文を Claude が訳します。開いている間にもう一度押すと閉じます。" : "「翻訳」で「翻訳を使う」をオンにすると使えます。")
        UtterCardDivider()
        RecordingShortcutRow(
          model: model, title: "気軽に聞く", shortcut: \.askShortcut,
          issueKinds: [.askShortcut, .askShortcutConflict],
          acceptsModifierOnly: false,
          caption: model.form.askEnabled
            ? "Claude に質問する小さな画面を開きます。文を選んでいれば、その文を添えます。"
            : "「気軽に聞く」で「気軽に聞くを使う」をオンにすると使えます。")
      }
      SettingsCardSection(title: "録音表示") {
        UtterToggleRow(
          title: "話した言葉を表示する", detail: spokenWordsCaption,
          isOn: $model.form.showsSpokenWords
        )
        .disabled(model.form.insertsWhileSpeaking)
        UtterCardDivider()
        UtterSettingRow(
          title: "録音中の位置",
          detail: "文字を入れるときの表示は、文と重ならないよう、いつも上に出します。次の録音から変わります。"
        ) {
          Picker("録音中の位置", selection: $model.form.hudPlacement) {
            ForEach(HUDPlacement.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterSettingRow(title: "大きさ", detail: "次の録音から変わります。") {
          Picker("大きさ", selection: $model.form.hudSize) {
            ForEach(HUDSize.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "効果音を鳴らす",
          detail: "録音を始めたとき・止めたとき・キャンセルしたときに短い音を鳴らします。次の録音から変わります。",
          isOn: $model.form.sessionSoundsEnabled)
      }
      LaunchAtLoginSection(model: launchAtLogin)
    }
  }
}

// MARK: - AIと料金

/// 料金・各サービスの API キーとサインイン・モデル名・単価（AI-01, AI-04, AI-05, AC-12）
private struct AISettingsTab: View {
  @Bindable var model: SettingsModel
  let consent: ConsentSettingsModel
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// Claude API キー。この欄で Keychain にすぐ保存する（AC-12）
  let apiKey: APIKeySettingsModel
  /// OpenAI API キー（クラウド STT と共用）。この欄で Keychain にすぐ保存する
  let openAIAPIKey: APIKeySettingsModel
  let usageStatistics: UsageStatisticsModel
  let openPrivacy: () -> Void

  /// OpenAI API キー方式の説明（AI-01, AI-04, AI-05, AC-06, CTX-03）
  static let openAIAPIKeyCaption = [
    "「ChatGPT（API キー）」は、あなたの OpenAI の API キーで文章を OpenAI へ送って整えます。使ったぶんの料金がかかります。",
    "送るのは、整える本文・文体の区分・辞書の語だけです。",
    "送信の許可（Sign in with ChatGPT と共通）・OpenAI の API キー・モデル名がそろうまで送らず、この Mac の中で整えます。",
    "月の上限を入れたときは、そのモデルの単価もあり、上限に収まるときだけ送ります。",
    "失敗したときはこの Mac の中で整え、ほかのサービスへは切り替えません。",
  ].joined()

  var body: some View {
    SettingsTabPage {
      CostSections(model: model)
      UsageStatisticsSections(
        statistics: usageStatistics, cost: model.cost, display: model.costDisplay(for:),
        openPrivacy: openPrivacy, refreshCost: { await model.refreshCost() })
      APIKeySection(model: apiKey, labels: .claude)
        .onAppear { apiKey.fieldAppeared() }
        .onDisappear { apiKey.fieldDisappeared() }
        .onAppear { consent.reload() }
      ConsentToggleSection(
        title: SettingsNavigation.claudeConsentSection, model: consent,
        rows: [
          ("文章：話した言葉を送る", .textRefinement(.claude)),
          ("声で編集：選んだ文と指示を送る", .editSelection(.claude)),
          ("翻訳：訳す文を送る", .translation(.claude)),
          ("質問：質問と添えた文を送る", .ask(.claude)),
        ])
      ChatGPTAccountSection(
        account: chatGPTAccount, modelName: $model.form.chatGPTRefinementModel)
      if model.form.notices.contains(.chatGPTModelNotSelected) {
        NoticeText(notice: .chatGPTModelNotSelected)
      }
      APIKeySection(model: openAIAPIKey, labels: .openAI)
        .onAppear { openAIAPIKey.fieldAppeared() }
        .onDisappear { openAIAPIKey.fieldDisappeared() }
      ConsentToggleSection(
        title: "OpenAI へ送ってよいもの", model: consent,
        rows: [
          ("文章：話した言葉を送る（ChatGPT）", .textRefinement(.chatGPT)),
          ("音声：録音した音声を送る", .speechRecognition),
        ])
      SettingsCardSection(title: "モデル名", footer: Self.openAIAPIKeyCaption) {
        UtterSettingRow(
          title: "文章に使う Claude のモデル名",
          detail: "標準は \(AppSettings.defaultRefinementModel)。モデルの廃止・改名に合わせて変えられます。"
        ) {
          SettingsTextField(
            model: model, placeholder: "Claude のモデル名", text: $model.form.refinementModel
          )
          .settingsField(width: 240)
        }
        IssueText(issues: model.issues(in: [.refinementModelEmpty]))
        UtterCardDivider()
        UtterSettingRow(
          title: "OpenAI の API キーで使うモデル名", detail: "「文章」で「ChatGPT（API キー）」を選んだときに使います。"
        ) {
          SettingsTextField(
            model: model, placeholder: "OpenAI のモデル名", text: $model.form.openAIRefinementModel
          )
          .settingsField(width: 240)
        }
        if model.form.notices.contains(.openAIModelNotEntered) {
          NoticeText(notice: .openAIModelNotEntered)
        }
      }
      PriceTableSection(model: model)
    }
  }
}

// MARK: - 費用

/// 今月の推定費用・月次予算・単価表（AI-04, AI-05）。「AIと料金」に並べる
private struct CostSections: View {
  @Bindable var model: SettingsModel

  var body: some View {
    SettingsCardSection(title: "今月の料金") {
      EstimatedCostView(state: model.cost, display: model.costDisplay(for:))
    }
    SettingsCardSection(
      title: "月の上限",
      footer:
        "使ったぶんの料金がかかる送信は、この金額に収まるときだけ行います。ChatGPT プランでの送信は対象外です。円で入れた上限は、公開の為替レート（欧州中央銀行の公表値）を自動で取り、ドルに直して判定します。取りに行くのは円の上限を入れたときだけで、送るのは通貨の組だけです。"
    ) {
      UtterSettingRow(title: "上限（円）") {
        SettingsTextField(model: model, placeholder: "空欄なら上限なし", text: $model.form.budgetLimit)
          .settingsField(width: 160)
      }
      IssueText(issues: model.issues(in: [.budgetLimit]))
      if let rate = model.exchangeRateNote {
        UtterCardDivider()
        UtterValueRow(title: "為替レート", value: rate)
      }
      ForEach(model.form.notices.filter(\.isCostNotice), id: \.self) {
        NoticeText(notice: $0)
      }
      if model.form.legacyBudget != nil {
        UtterSettingRow(title: "以前の月の上限") {
          Button("消して円の欄を使う") { model.form.clearLegacyBudget() }
        }
      }
    }
  }
}

/// モデルの単価（AI-05）。料金の目安と上限の判定に使う
private struct PriceTableSection: View {
  @Bindable var model: SettingsModel

  var body: some View {
    SettingsCardSection(
      title: "モデルの単価（100万トークンあたり・ドル）",
      footer: "単価はプロバイダーの公開価格を見て入力し、更新日を合わせて直してください。"
    ) {
      PriceUpdatedOnRow(model: model)
      IssueText(issues: model.issues(in: [.priceUpdatedOnMissing]))
      UtterCardDivider()
      // モデル名・入力・出力の単価を1行に並べるため、共通の設定の行には載せない
      ForEach($model.form.priceRows) { $row in
        VStack(alignment: .leading, spacing: 0) {
          SettingsPlainRow {
            SettingsTextField(model: model, placeholder: "モデル名", text: $row.model)
              .textFieldStyle(.roundedBorder)
            SettingsTextField(model: model, placeholder: "入力", text: $row.inputPerMillionTokens)
              .settingsField(width: 90)
            SettingsTextField(model: model, placeholder: "出力", text: $row.outputPerMillionTokens)
              .settingsField(width: 90)
            Button {
              model.form.removePriceRow(id: row.id)
            } label: {
              Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("この行を削除")
          }
          IssueText(issues: model.issues(forRow: row.id))
        }
        UtterCardDivider()
      }
      SettingsPlainRow {
        Button("単価を追加") { model.type { model.form.addPriceRow() } }
      }
    }
  }
}

private struct PriceUpdatedOnRow: View {
  @Bindable var model: SettingsModel
  private let calendar = Calendar.current

  var body: some View {
    UtterSettingRow(title: "更新日") {
      if let day = model.form.priceUpdatedOn, let date = SettingsForm.date(of: day, in: calendar) {
        HStack {
          DatePicker(
            "更新日",
            selection: Binding(
              get: { date },
              set: { model.form.priceUpdatedOn = SettingsForm.calendarDay(of: $0, in: calendar) }),
            displayedComponents: .date
          )
          .labelsHidden()
          Button("消す") { model.form.priceUpdatedOn = nil }
        }
        .fixedSize()
      } else {
        Button("今日の日付を入れる") {
          model.form.priceUpdatedOn = SettingsForm.calendarDay(of: Date(), in: calendar)
        }
      }
    }
  }
}

private struct EstimatedCostView: View {
  let state: SettingsModel.CostState
  let display: (EstimatedCostSummary) -> CostDisplay

  var body: some View {
    switch state {
    case .loading:
      SettingsPlainRow {
        ProgressView().controlSize(.small)
      }
    case .summary(let summary):
      let display = display(summary)
      UtterValueRow(
        title: "推定費用（\(summary.month.year)年\(summary.month.month)月）",
        value: display.amount(summary.estimatedSpent))
      if summary.reserved > 0 {
        UtterCardDivider()
        UtterValueRow(title: "送信中の見込み", value: display.amount(summary.reserved))
      }
      UtterCardDivider()
      UtterValueRow(title: "月の上限", value: display.limit ?? "上限なし")
      if let remaining = display.remaining {
        UtterCardDivider()
        UtterValueRow(title: "残り（目安）", value: remaining)
      }
      if let rateNote = display.rateNote {
        UtterCardDivider()
        UtterValueRow(title: "円への換算", value: rateNote)
      }
      UtterCardDivider()
      UtterValueRow(
        title: "計算に使ったモデルの単価の更新日",
        value:
          "\(String(summary.priceTableUpdatedOn.year))/\(summary.priceTableUpdatedOn.month)/\(summary.priceTableUpdatedOn.day)"
      )
      if summary.excludesUnpricedUsage {
        SettingsCaption("今月は、送信したときに単価がなかったモデルの分を含みません。後から単価を入れても、その分は計算し直しません。")
      }
      SettingsCaption("トークン使用量とモデルの単価から計算した推定値です。プロバイダーの請求額や API クレジットの残高ではありません。")
    case .unavailable(let reason):
      SettingsPlainRow {
        Text(Self.message(for: reason))
          .foregroundStyle(UtterTheme.windowSecondaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
    case .unreadable:
      SettingsPlainRow {
        Text("推定費用の記録を読み込めませんでした。").foregroundStyle(.red)
      }
    }
  }

  private static func message(for reason: CloudCostBridge.Unavailable) -> String {
    switch reason {
    case .exchangeRateUnavailable:
      "円の上限をドルに直す為替レートをまだ取れていません。取れるまで、クラウドへの送信は止めています。"
    case .priceTableIncomplete:
      "モデルの単価と更新日を入れると、推定費用を表示します。"
    case .currencyMismatch:
      "月の上限とモデルの単価の通貨が異なるため、推定費用を表示できません。"
    case .invalidMonth:
      "今月の年月を集計に使えないため、推定費用を表示できません。"
    case .usageInOtherCurrency:
      "今月、別の通貨で推定費用が記録されています。換算はしないため、今月は推定費用を表示できず、月の上限に収まるかも確かめられません。"
    }
  }
}

// MARK: - 文章

/// 文体（TXT-01）・文章を整える場所（AI-01, AI-04）・記号の名前（TXT-05）・辞書の編集画面への案内（TXT-03）
private struct TextSettingsTab: View {
  @Bindable var model: SettingsModel
  let models: SettingsModels
  let openDictionary: () -> Void

  /// 失敗時の切り替えの説明（AI-04, AC-06）
  static let fallbackCaption = [
    "Claude か ChatGPT（ChatGPT プラン）で失敗したら、もう一方で1回だけ整え直します。",
    "切り替え先へは、その送信先への送信を許可していて、API キー（Claude）またはサインインとモデル（ChatGPT）が",
    "そろったときだけ送ります。月の上限を入れたときは、Claude へは単価もあって上限に収まるときだけ送ります",
    "（ChatGPT プランには月の上限を使いません）。送れなければ、この Mac の中で整えます。",
    "「ChatGPT（API キー）」へは切り替えません。",
  ].joined()

  /// 足りない間にどうなるか。利用上限で停止中のときなどは、切り替えがオンならもう一方へ送る（AI-04, AC-06）
  private var missingCaption: String {
    let form = model.form
    let switches =
      form.cloudRefinementFallbackEnabled
      && (form.provider == .claude || form.provider == .chatGPTSignIn)
    return switches
      ? "そろうまでは、この Mac の中で整えるか、もう一方へ送って整えます。" : "そろうまでは、この Mac の中で整えます。"
  }

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(
        title: "文体",
        footer: "アプリやサイトごとの書き分け（丁寧・簡潔など）は「アプリ別」タブで選びます。メニューからも切り替えられます。"
      ) {
        Picker("文体", selection: $model.form.refinementMode) {
          ForEach(RefinementModeSetting.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .padding(.vertical, UtterSpacing.small)
      }
      SettingsCardSection(title: "文章を整える場所") {
        Picker("文章を整える場所", selection: $model.form.provider) {
          ForEach(RefinementProviderChoice.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .padding(.vertical, UtterSpacing.small)
        if model.form.refinementMode == .raw {
          SettingsCaption("文体が「そのまま」の間は、文章を整えず、そのための送信もしません。")
        } else if model.form.provider != .localBasic {
          UtterCardDivider()
          CloudReadinessRow(
            models: models, use: .refinement(model.form.provider),
            fallback: missingCaption)
        }
        if model.form.provider == .claude || model.form.provider == .chatGPTSignIn {
          UtterCardDivider()
          UtterToggleRow(
            title: "失敗したら、もう一方で整え直す", detail: Self.fallbackCaption,
            isOn: $model.form.cloudRefinementFallbackEnabled)
        }
      }
      SpokenSymbolSection(
        isEnabled: $model.form.spokenSymbolConversionEnabled,
        disabledSymbols: $model.form.disabledSpokenSymbols)
      SettingsCardSection(
        title: "辞書",
        footer: "辞書の置き換えは、文章を整える前にこの Mac で行います。クラウドで文章を整えるときは、辞書の語を手がかりとして送ります。"
      ) {
        UtterSettingRow(title: "ユーザー辞書") {
          Button("辞書を編集…", action: openDictionary)
        }
      }
    }
  }
}

/// 話した記号の名前を記号にする変換（TXT-05, #289）の全体のオン・オフと記号ごとのオフ
private struct SpokenSymbolSection: View {
  @Binding var isEnabled: Bool
  /// オフにした記号（`SpokenSymbol` の rawValue）
  @Binding var disabledSymbols: Set<String>

  static let caption = [
    "「スラッシュ」「ハイフン」など話した記号の名前を、英数字の間などで記号に変えます（例: src スラッシュ app → src/app）。",
    "カタカナの製品名も正式な表記にします（例: クラウドフレア → Cloudflare）。",
    "文体が「そのまま」のときは変えません。表にない語を記号にしたいときは、辞書の用語置換ルールで足してください。",
  ].joined()

  var body: some View {
    SettingsCardSection(title: "記号の名前", footer: Self.caption) {
      UtterToggleRow(title: "話した記号の名前を記号にする", isOn: $isEnabled)
      UtterCardDivider()
      DisclosureGroup("記号ごとのオン・オフ") {
        // 記号は等幅で見せるため、共通のトグルの行（名前は本文の書体）ではなく、名前を2行で出すスイッチにする
        ForEach(SpokenSymbolTable.builtIn.symbolSummaries) { summary in
          Toggle(isOn: binding(for: summary.symbol)) {
            VStack(alignment: .leading) {
              Text(summary.outputs.map(String.init).joined(separator: " "))
                .font(.body.monospaced())
                .foregroundStyle(UtterTheme.windowText)
              Text(summary.names.joined(separator: "・"))
                .font(UtterTypography.caption)
                .foregroundStyle(UtterTheme.windowSecondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .toggleStyle(.switch)
          .tint(UtterTheme.windowAccent)
          .padding(.vertical, UtterSpacing.extraSmall)
        }
      }
      .foregroundStyle(UtterTheme.windowText)
      .padding(.vertical, UtterSpacing.small)
      // 文字の色を固定しているため、共通の行と同じく、操作できないときは自前で淡くする
      .opacity(isEnabled ? 1 : 0.5)
      .disabled(!isEnabled)
    }
  }

  private func binding(for symbol: SpokenSymbol) -> Binding<Bool> {
    Binding(
      get: { !disabledSymbols.contains(symbol.rawValue) },
      set: { isOn in
        if isOn {
          disabledSymbols.remove(symbol.rawValue)
        } else {
          disabledSymbols.insert(symbol.rawValue)
        }
      })
  }
}

// MARK: - アプリ別

/// アプリ別・サイト別の文体（CTX-01, CTX-02）と除外アプリ（7章, AC-12）
private struct AppSpecificSettingsTab: View {
  @Bindable var model: SettingsModel

  var body: some View {
    SettingsTabPage {
      StyleSections(model: model)
      ExcludedAppsSection(model: model)
    }
  }
}

// MARK: - スタイル

/// アプリ別・サイト別のスタイルの上書きと既定の対応表（CTX-01, CTX-02）。
/// 上書きの行は入力欄・スタイルの選択・削除のボタンを1行に並べるため、共通の設定の行には載せず、カードの中に置く
private struct StyleSections: View {
  @Bindable var model: SettingsModel

  var body: some View {
    SettingsCardSection(
      title: "アプリごとの文体",
      footer: "ここにないアプリは、種類（チャット・メールなど）に合わせて自動で選びます。"
    ) {
      ForEach($model.form.appStyleRows) { $row in
        StyleOverrideRowView(
          model: model, placeholder: "bundle ID（例: com.apple.mail）", row: $row,
          issues: model.issues(forRow: row.id)
        ) {
          model.form.removeAppStyleRow(id: row.id)
        }
        UtterCardDivider()
      }
      SettingsPlainRow {
        Button("アプリを追加") { model.type { model.form.addAppStyleRow() } }
      }
    }
    SettingsCardSection(title: "サイトごとの文体") {
      UtterToggleRow(
        title: "サイトごとに文体を変える",
        detail: "ブラウザで開いているサイトの名前を読みます。外へは送りません。話しながら入れるのが合わないサイトの見分けにも使います。オフにしても一覧は残ります。",
        isOn: $model.form.siteIdentificationAllowed)
      UtterCardDivider()
      ForEach($model.form.siteStyleRows) { $row in
        StyleOverrideRowView(
          model: model, placeholder: "サイト（例: mail.example.com）", row: $row,
          issues: model.issues(forRow: row.id)
        ) {
          model.form.removeSiteStyleRow(id: row.id)
        }
        UtterCardDivider()
      }
      SettingsPlainRow {
        Button("サイトを追加") { model.type { model.form.addSiteStyleRow() } }
      }
    }
    SettingsCardSection(
      title: "種類ごとの文体",
      footer: "区分（チャット・メール・コード・ターミナル・文書）ごとのオン/オフは、本体ウィンドウの「文体」で切り替えます。"
    ) {
      DisclosureGroup("自動で選ぶ文体の一覧（\(AppStyleResolver.builtInStyles.count) 件）") {
        ForEach(AppStyleResolver.builtInStyles.sorted(by: { $0.key < $1.key }), id: \.key) {
          UtterValueRow(title: $0.key, value: $0.value.label)
        }
      }
      .foregroundStyle(UtterTheme.windowText)
      .padding(.vertical, UtterSpacing.small)
    }
  }
}

private struct StyleOverrideRowView: View {
  let model: SettingsModel
  let placeholder: String
  @Binding var row: SettingsForm.StyleOverrideRow
  let issues: [SettingsIssue]
  let onRemove: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsPlainRow {
        SettingsTextField(model: model, placeholder: placeholder, text: $row.key)
          .textFieldStyle(.roundedBorder)
        Picker("文体", selection: $row.style) {
          ForEach(RefinementStyle.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .labelsHidden()
        .frame(width: 200)
        Button(action: onRemove) {
          Image(systemName: "minus.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("この行を削除")
      }
      IssueText(issues: issues)
    }
  }
}

// MARK: - 除外アプリ

/// 除外アプリの一覧（7章, AC-12）。行は入力欄・アプリ名・削除のボタンを並べるため、共通の設定の行には載せず、カードの中に置く
private struct ExcludedAppsSection: View {
  @Bindable var model: SettingsModel
  /// 「起動中のアプリから追加」の候補。タブを開いたとき・一覧を変えたとき・アプリの起動と終了で読み直す
  @State private var candidates: [ExcludedAppCandidate] = []

  var body: some View {
    SettingsCardSection(
      title: "utter を使わないアプリ",
      footer: "ここに入れたアプリでは、録音も送信もしません。履歴も残しません。"
    ) {
      ForEach($model.form.excludedAppRows) { $row in
        ExcludedAppRowView(model: model, row: $row, issues: model.issues(forRow: row.id)) {
          model.form.removeExcludedAppRow(id: row.id)
        }
        UtterCardDivider()
      }
      if model.form.excludedAppRows.isEmpty {
        SettingsPlainRow {
          Text("まだありません。").foregroundStyle(UtterTheme.windowSecondaryText)
        }
        UtterCardDivider()
      }
      SettingsPlainRow {
        Button("bundle ID で追加") { model.type { model.form.addExcludedAppRow() } }
        Menu("起動中のアプリから追加") {
          if candidates.isEmpty {
            Text("追加できるアプリがありません")
          }
          ForEach(candidates) { candidate in
            Button("\(candidate.name)（\(candidate.bundleID)）") {
              model.form.addExcludedApp(bundleID: candidate.bundleID)
            }
          }
        }
        .fixedSize()
      }
    }
    .onAppear(perform: reloadCandidates)
    // 入力の1文字ごとではなく、一覧に入っているアプリが変わったときだけ読み直す
    .onChange(of: listedApps) { reloadCandidates() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didLaunchApplicationNotification)
    ) { _ in reloadCandidates() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didTerminateApplicationNotification)
    ) { _ in reloadCandidates() }
  }

  private func reloadCandidates() {
    let running = NSWorkspace.shared.runningApplications.map {
      ExcludedAppCandidate.RunningApp(
        bundleID: $0.bundleIdentifier, name: $0.localizedName,
        isRegular: $0.activationPolicy == .regular)
    }
    candidates = ExcludedAppCandidate.candidates(
      from: running, ownBundleID: Bundle.main.bundleIdentifier, form: model.form)
  }

  /// 一覧に入っているアプリ（大文字・小文字と前後の空白を除いた bundle ID）
  private var listedApps: Set<String> {
    Set(
      model.form.excludedAppRows.map {
        $0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      })
  }
}

private struct ExcludedAppRowView: View {
  let model: SettingsModel
  @Binding var row: SettingsForm.ExcludedAppRow
  let issues: [SettingsIssue]
  let onRemove: () -> Void
  /// インストールされているアプリの名前。bundle ID が変わったときだけ引き直す
  @State private var appName: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingsPlainRow {
        SettingsTextField(
          model: model, placeholder: "bundle ID（例: com.example.app）", text: $row.bundleID
        )
        .textFieldStyle(.roundedBorder)
        if let appName {
          Text(appName).foregroundStyle(UtterTheme.windowSecondaryText).lineLimit(1)
        }
        Button(action: onRemove) {
          Image(systemName: "minus.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("この行を削除")
      }
      IssueText(issues: issues)
    }
    .task(id: row.bundleID) {
      appName = Self.appName(for: row.bundleID)
    }
  }

  /// インストールされているアプリの名前。見つからなければ `nil`
  private static func appName(for bundleID: String) -> String? {
    let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard SettingsForm.isPlausibleBundleID(trimmed),
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed)
    else { return nil }
    return FileManager.default.displayName(atPath: url.path)
  }
}
