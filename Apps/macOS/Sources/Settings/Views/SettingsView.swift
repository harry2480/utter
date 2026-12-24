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
/// 録音とショートカット・文体と辞書・整形の実行先と費用・アプリ別の設定・プライバシー・認識モデルと省電力・使用量の7つのタブに分ける。
/// 検証・保存・表示値は `SettingsModel` / `SettingsForm` / `CloudCostBridge` が持ち、ここは並べるだけにする。
/// 入力はまとめて「保存」で検証・保存する（数値・通貨・サイトなどの入力途中の値を保存しない）。
/// API キー（AC-12）とサインイン（#50）は、それぞれの欄で Keychain にすぐ保存し、下の「保存」とは別に扱う。
/// 「ログイン時に開く」（WIN-06）も、押すとすぐにシステムへ登録・解除し、下の「保存」とは別に扱う。
struct SettingsView: View {
  @Bindable var model: SettingsModel
  /// 「整形の実行先と費用」タブの Claude API キーの状態。キーは Keychain に即時に保存し、下の「保存」とは別に扱う（AC-12）
  let apiKeyModel: APIKeySettingsModel
  /// OpenAI API キーの状態。「認識モデルと省電力」タブ（クラウド STT, #188）と、「整形の実行先と費用」タブで
  /// OpenAI API キー方式（#58）を選んだときに出す。同じキーを使う
  let openAIAPIKeyModel: APIKeySettingsModel
  /// 「整形の実行先と費用」タブの Sign in with ChatGPT（#50）の状態。サインインは Keychain に即時に保存し、下の「保存」とは別に扱う
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// 「録音とショートカット」タブの「ログイン時に開く」の状態（WIN-06）
  let launchAtLogin: LaunchAtLoginSettingsModel
  /// 「認識モデルと省電力」タブに出すローカルのエンジン。ビルド設定で選び、この画面では変えない（未選択なら `nil`）。
  /// ローカルのエンジンとクラウド STT のどちらを使うかは、このタブで選んで「保存」する（#188）
  let sttEngine: STTEngineKind?
  /// 「認識モデルと省電力」タブのモデルの取得状態。モデルの取得・削除はタブのボタンからだけ行う（PERM-03）
  let speechModel: SpeechModelSettingsModel?
  /// 選んでいるタブ。本体ウィンドウのスタイル画面から「アプリ別の設定」を開くときにも使う（#316）
  let navigation: SettingsNavigation
  /// 「使用量」タブの統計（#297）
  let usageStatistics: UsageStatisticsModel
  /// 「文体と辞書」タブの「辞書を編集…」。本体ウィンドウの辞書画面に切り替える（#329）
  let openDictionary: () -> Void

  /// - Parameters:
  ///   - models: 設定の状態一式（`UtterApp` が1つ持つ）
  ///   - openDictionary: 本体ウィンドウの辞書画面に切り替える（#329）
  init(models: SettingsModels, openDictionary: @escaping () -> Void) {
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
      topTabs
      Divider()
      detailArea
      Divider()
      SettingsFooter(model: model)
        .padding()
    }
    .background(UtterTheme.pageBackground)
    .tint(UtterTheme.accent)
    // タブの中身は、もとの設定のウィンドウ（860 − 左の一覧 230）と同じ幅を下回らない（#324）
    .frame(minWidth: 630)
    .onAppear {
      // ほかに表示中の画面がなければ読み直す（閉じて開き直したら、保存していない入力を捨てる, #324）
      model.screenAppeared()
      // メニューで変えた文体・整形の実行先を、開いたままの画面にも反映する（#197）
      model.followStoreChanges()
      Task { await model.refreshCost() }
    }
    .onDisappear { model.screenDisappeared() }
    .onChange(of: model.costInputsVersion) {
      Task { await model.refreshCost() }
    }
  }

  private var detailArea: some View {
    detail
      .scrollContentBackground(.hidden)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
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
          navigation.selection == tab ? Color.primary.opacity(0.1) : Color.clear,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fontWeight(navigation.selection == tab ? .bold : .regular)
    .accessibilityAddTraits(navigation.selection == tab ? .isSelected : [])
  }

  @ViewBuilder private var detail: some View {
    switch navigation.selection {
    case .recording:
      RecordingSettingsTab(model: model, launchAtLogin: launchAtLogin)
    case .styleAndDictionary:
      StyleAndDictionarySettingsTab(model: model, openDictionary: openDictionary)
    case .refinement:
      RefinementSettingsTab(
        model: model, chatGPTAccount: chatGPTAccount, apiKey: apiKeyModel,
        openAIAPIKey: openAIAPIKeyModel)
    case .translation:
      TranslationSettingsTab(model: model)
    case .ask:
      AskSettingsTab(model: model)
    case .apps:
      AppSpecificSettingsTab(model: model)
    case .privacy:
      PrivacySettingsTab(model: model)
    case .speechRecognition:
      speechRecognitionTab
    case .usage:
      UsageStatisticsSettingsTab(
        statistics: usageStatistics, cost: model.cost, display: model.costDisplay(for:),
        openPrivacy: { navigation.show(.privacy) },
        refreshCost: { await model.refreshCost() })
    }
  }

  private var speechRecognitionTab: some View {
    SpeechRecognitionSettingsTab(
      settings: model, engine: sttEngine, model: speechModel, openAIAPIKey: openAIAPIKeyModel)
  }
}

private struct SettingsFooter: View {
  let model: SettingsModel

  /// 「保存しました」を出しておく時間
  private static let savedNoticeDuration: Duration = .seconds(3)

  var body: some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 4) {
        if model.saveFailed {
          Text("設定を保存できませんでした。").foregroundStyle(.red)
        } else if !model.issues.isEmpty {
          Text("入力に問題があるため保存していません（\(model.issues.count) 件）。各タブの赤字を確認してください。")
            .foregroundStyle(.red)
        } else if model.hasUnsavedChanges {
          Text("保存していない変更があります。").foregroundStyle(.secondary)
        } else if model.showsSavedNotice {
          Label("保存しました", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
        }
      }
      .font(.callout)
      Spacer()
      // 変更がない間は押しても何も変わらないため、押せなくする
      Button("元に戻す") { model.revert() }
        .disabled(!model.hasUnsavedChanges)
      Button("保存") {
        if model.save() {
          Task { await model.refreshCost() }
        }
      }
      .keyboardShortcut(.defaultAction)
      .disabled(!model.hasUnsavedChanges)
    }
    .task(id: model.savedNoticeID) {
      guard model.showsSavedNotice else { return }
      let id = model.savedNoticeID
      try? await Task.sleep(for: Self.savedNoticeDuration)
      guard !Task.isCancelled else { return }
      model.hideSavedNotice(id: id)
    }
  }
}

// MARK: - 録音とショートカット

private struct RecordingSettingsTab: View {
  @Bindable var model: SettingsModel
  let launchAtLogin: LaunchAtLoginSettingsModel
  /// 有効なシステムのショートカット（修飾キー単独の Push-to-talk を使えない理由を出すため, #404）。画面を開いたときに読む
  @State private var systemShortcuts: [ShortcutBinding] = []

  /// Edit Mode のショートカットの説明（AC-14, AC-06）
  static let editModeCaption = [
    "録音とは別のキーを割り当てます。未割り当ての間は Edit Mode を使いません。",
    "Fn（地球儀キー）＋英字・数字（Fn＋J など）も割り当てられます（アクセシビリティの許可が要ります）。",
    "押すと選択テキストを読み、指示を録音します。もう一度押すと録音を止め、選択テキストと指示を Claude へ送って編集案を表示します。",
    "送るには、クラウド送信の同意の画面で「選択テキストの編集」への同意と、Claude API キー・月次予算・単価表が要ります。",
  ].joined()

  /// 「話した言葉を表示する」の説明（AC-03）
  private var spokenWordsCaption: String {
    if model.form.insertsWhileSpeaking {
      return "「話しながら入れる」を選んでいる間は使えません。"
    }
    guard model.form.showsSpokenWords else { return "録音中は、波形と時間だけを出します。" }
    return model.form.cloudSpeechRecognitionEnabled
      ? "クラウド音声認識を使う間は、録音中に文字が届かないため出ません。" : "録音中の表示の下に、話した言葉を出します。"
  }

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
      LaunchAtLoginSection(model: launchAtLogin)
      SettingsCardSection(title: "録音") {
        RecordingShortcutRow(model: model)
        UtterCardDivider()
        UtterSettingRow(title: "録音の操作") {
          Picker("録音の操作", selection: $model.form.recordingTrigger) {
            ForEach(ShortcutTriggerMode.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        // 記録した後に操作方式を Push-to-talk に変えたときも、保存する前に使えない理由を出す（#404）
        if let issue = model.form.recordingTriggerIssue(systemShortcuts: systemShortcuts) {
          SettingsErrorText(issue.message)
        }
        UtterCardDivider()
        UtterSettingRow(
          title: "最大録音時間", detail: "1〜60 分。上限に達したら録音を止め、それまでの音声を入力します。"
        ) {
          HStack {
            SettingsTextField(model: model, placeholder: "分", text: $model.form.maxRecordingMinutes)
              .multilineTextAlignment(.trailing)
              .settingsField(width: 80)
            Text("分")
          }
        }
        IssueText(issues: model.issues(in: [.maxRecordingDuration]))
        UtterCardDivider()
        UtterSettingRow(
          title: "入力感度",
          detail: "小さい声でも入力しやすくします。上げると周りの雑音も大きくなります。次の録音から変わります。"
        ) {
          Picker("入力感度", selection: $model.form.inputSensitivity) {
            ForEach(InputSensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
      }
      SettingsCardSection(title: "録音中・処理中の操作") {
        UtterSettingRow(
          title: "認識・整形の途中でもう一度押したとき",
          detail: "録音中に押したときは、操作の方式に従って録音を止めます。入力欄への入力が始まった後は取り消しません。"
        ) {
          Picker("認識・整形の途中でもう一度押したとき", selection: $model.form.pressWhileProcessing) {
            ForEach(ShortcutPressWhileProcessing.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "Esc でキャンセルする", detail: Self.escapeCaption,
          isOn: $model.form.escapeCancelEnabled)
      }
      SettingsCardSection(title: "Edit Mode（選択テキストを音声の指示で編集）") {
        RecordingShortcutRow(
          model: model, title: "Edit Mode のショートカット", shortcut: \.editModeShortcut,
          issueKinds: [.editModeShortcut, .editModeShortcutSameAsRecording],
          acceptsModifierOnly: false, caption: Self.editModeCaption)
      }
      SettingsCardSection(title: "文字を入れるタイミング") {
        UtterSettingRow(
          title: "入れ方",
          detail: model.form.insertsWhileSpeaking ? Self.realtimeDirectCaption : nil
        ) {
          Picker("入れ方", selection: $model.form.insertsWhileSpeaking) {
            Text("話し終えてから、まとめて入れる").tag(false)
            Text("話しながら入れる（実験中）").tag(true)
          }
          .labelsHidden()
          .fixedSize()
        }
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
    }
    .onAppear { systemShortcuts = SystemShortcuts.loadEnabledBindings() }
  }
}

// MARK: - 整形の実行先と費用

private struct RefinementSettingsTab: View {
  @Bindable var model: SettingsModel
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// Claude API キー。この欄で Keychain にすぐ保存し、下の「保存」とは別に扱う（AC-12）
  let apiKey: APIKeySettingsModel
  /// OpenAI API キー（クラウド STT と共用）。OpenAI API キー方式を選んだときだけ出す。この欄で Keychain にすぐ保存する
  let openAIAPIKey: APIKeySettingsModel

  /// 失敗時の切り替えの説明（AI-04, AC-06）
  static let fallbackCaption = [
    "Claude か ChatGPT（Sign in with ChatGPT）の整形が失敗したら、もう一方で1回だけ整形し直します。既定はオフです。",
    "切り替え先へは、その送信先への送信に同意していて、API キーと予算（Claude）またはサインインとモデル（ChatGPT）が",
    "そろっているときだけ送ります。そろわなければ送らず、この Mac で整形します。",
    "OpenAI API キー方式へは切り替えず、OpenAI API キー方式を選んでいるときは切り替えません。",
  ].joined()

  /// OpenAI API キー方式の説明（AI-01, AI-04, AI-05, AC-06, CTX-03）
  static let openAIAPIKeyCaption = [
    "OpenAI API キー方式は、あなたの OpenAI API キーで ChatGPT（OpenAI）へ送って整形します。API の利用料がかかります。",
    "送るのは整形する本文・スタイル区分・辞書語だけです。",
    "送信の同意（Sign in with ChatGPT と同じ「ChatGPT」への同意）・下の OpenAI API キー・整形用モデル名・",
    "月次予算と、単価表のそのモデルの単価がそろうまで送らず、この Mac で整形します。",
    "失敗したときは Local Basic で整形し、Sign in with ChatGPT や Claude へは切り替えません。",
  ].joined()

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "処理系") {
        Picker("処理系", selection: $model.form.provider) {
          ForEach(RefinementProviderChoice.allCases) { choice in
            Text(choice.label).tag(choice)
          }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .padding(.vertical, UtterSpacing.small)
        SettingsCaption(
          "ChatGPT は、ChatGPT プランを使う Sign in with ChatGPT と、OpenAI API キーを使う OpenAI API キー方式を別々に選びます。"
        )
        switch model.form.provider {
        case .claude:
          SettingsCaption("Claude へは、送信の同意がない間は送信しません。API キーはこのタブの下で、同意は別の画面で設定します。")
        case .chatGPTSignIn:
          SettingsCaption("ChatGPT へは、送信の同意とサインインがそろうまで送信しません。同意は別の画面で設定します。")
        case .openAIAPIKey:
          SettingsCaption("ChatGPT（OpenAI）へは、送信の同意・API キー・モデル名・予算がそろうまで送信しません。同意は別の画面で設定します。")
        case .localBasic:
          EmptyView()
        }
      }
      if model.form.provider == .chatGPTSignIn {
        ChatGPTAccountSection(
          account: chatGPTAccount, modelName: $model.form.chatGPTRefinementModel)
        if model.form.notices.contains(.chatGPTModelNotSelected) {
          NoticeText(notice: .chatGPTModelNotSelected)
        }
      }
      if model.form.provider == .openAIAPIKey {
        SettingsCardSection(title: "ChatGPT（OpenAI API キー方式）", footer: Self.openAIAPIKeyCaption) {
          UtterSettingRow(title: "OpenAI の整形用モデル名") {
            SettingsTextField(
              model: model, placeholder: "OpenAI の整形用モデル名", text: $model.form.openAIRefinementModel
            )
            .settingsField(width: 240)
          }
          if model.form.notices.contains(.openAIModelNotEntered) {
            NoticeText(notice: .openAIModelNotEntered)
          }
        }
      }
      SettingsCardSection(title: "Claude") {
        UtterSettingRow(
          title: "Claude の整形用モデル名",
          detail: "既定は \(AppSettings.defaultRefinementModel)。モデルの廃止・改名に合わせて変更できます。"
        ) {
          SettingsTextField(
            model: model, placeholder: "Claude の整形用モデル名", text: $model.form.refinementModel
          )
          .settingsField(width: 240)
        }
        IssueText(issues: model.issues(in: [.refinementModelEmpty]))
      }
      SettingsCardSection(title: "失敗したとき") {
        UtterToggleRow(
          title: "別のクラウドへ自動で切り替える", detail: Self.fallbackCaption,
          isOn: $model.form.cloudRefinementFallbackEnabled
        )
        // OpenAI API キー方式を選んでいる間は切り替えないため、操作できなくする（保存値は変えない）
        .disabled(model.form.provider == .openAIAPIKey)
      }
      CostSections(model: model)
      APIKeySection(model: apiKey, labels: .claude)
        .onAppear { apiKey.fieldAppeared() }
        .onDisappear { apiKey.fieldDisappeared() }
      if model.form.provider == .openAIAPIKey {
        APIKeySection(model: openAIAPIKey, labels: .openAI)
          .onAppear { openAIAPIKey.fieldAppeared() }
          .onDisappear { openAIAPIKey.fieldDisappeared() }
      }
    }
  }
}

// MARK: - 費用

/// 今月の推定費用・月次予算・単価表（AI-04, AI-05）。「整形の実行先と費用」タブに並べる
private struct CostSections: View {
  @Bindable var model: SettingsModel

  var body: some View {
    SettingsCardSection(title: "今月の推定費用") {
      EstimatedCostView(state: model.cost, display: model.costDisplay(for:))
    }
    SettingsCardSection(
      title: "月次予算",
      footer: "円で入れた上限は、公開の為替レート（欧州中央銀行の公表値）を自動で取り、ドルに直して判定します。取りに行くのは円の上限を入れたときだけで、送るのは通貨の組だけです。"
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
        UtterSettingRow(title: "以前の月次予算") {
          Button("消して円の欄を使う") { model.form.clearLegacyBudget() }
        }
      }
    }
    SettingsCardSection(
      title: "単価表（100万トークンあたり・ドル）",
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
        Button("単価を追加") { model.form.addPriceRow() }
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
      UtterValueRow(title: "月次予算", value: display.limit ?? "上限なし")
      if let remaining = display.remaining {
        UtterCardDivider()
        UtterValueRow(title: "予算の推定の残り", value: remaining)
      }
      if let rateNote = display.rateNote {
        UtterCardDivider()
        UtterValueRow(title: "円への換算", value: rateNote)
      }
      UtterCardDivider()
      UtterValueRow(
        title: "計算に使った単価表の更新日",
        value:
          "\(String(summary.priceTableUpdatedOn.year))/\(summary.priceTableUpdatedOn.month)/\(summary.priceTableUpdatedOn.day)"
      )
      SettingsCaption("トークン使用量と単価表から計算した推定値です。プロバイダーの請求額や API クレジットの残高ではありません。")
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
      "円の予算をドルに直す為替レートをまだ取れていません。取れるまで、クラウドへの送信は止めています。"
    case .priceTableIncomplete:
      "単価表の更新日を入れると、推定費用を表示します。"
    case .currencyMismatch:
      "予算と単価表の通貨が異なるため、推定費用を表示できません。"
    case .invalidMonth:
      "今月の年月を集計に使えないため、推定費用を表示できません。"
    case .usageInOtherCurrency:
      "今月、別の通貨で推定費用が記録されています。換算はしないため、今月は推定費用を表示できず、予算の判定もできません。"
    }
  }
}

// MARK: - 文体と辞書

/// 文体（整形モード, TXT-01）と、辞書の編集画面への案内（TXT-03）
private struct StyleAndDictionarySettingsTab: View {
  @Bindable var model: SettingsModel
  let openDictionary: () -> Void

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(
        title: "文体",
        footer: "アプリやサイトごとの書き分け（丁寧・簡潔など）は「アプリ別の設定」タブで選びます。メニューからも切り替えられます。"
      ) {
        Picker("文体", selection: $model.form.refinementMode) {
          ForEach(RefinementModeSetting.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .padding(.vertical, UtterSpacing.small)
      }
      SpokenSymbolSection(
        isEnabled: $model.form.spokenSymbolConversionEnabled,
        disabledSymbols: $model.form.disabledSpokenSymbols)
      SettingsCardSection(
        title: "辞書",
        footer: "辞書の置換は整形の前にこの Mac で行います。クラウドで整形するときは、辞書の語を整形の手がかりとして送ります。"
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

// MARK: - アプリ別の設定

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
      title: "アプリ別の上書き",
      footer: "上書きがないアプリは、下の既定の対応表から自動で選び、どれにも当たらなければ標準にします。"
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
        Button("アプリを追加") { model.form.addAppStyleRow() }
      }
    }
    SettingsCardSection(title: "サイト別の上書き") {
      UtterToggleRow(
        title: "Web サイト単位でスタイルを選ぶことを許可する",
        detail: "許可すると、前面のブラウザで表示中のサイトのホスト名を読みます。ホスト名・URL はクラウドへ送りません。許可を外しても一覧は残ります。",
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
        Button("サイトを追加") { model.form.addSiteStyleRow() }
      }
    }
    SettingsCardSection(
      title: "既定の対応表",
      footer: "区分（チャット・メール・コード・ターミナル・文書）ごとのオン/オフは、本体ウィンドウの「スタイル」で切り替えます。"
    ) {
      DisclosureGroup("アプリごとの既定のスタイル（\(AppStyleResolver.builtInStyles.count) 件）") {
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
        Picker("スタイル", selection: $row.style) {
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
      title: "除外アプリ",
      footer: "ここに追加したアプリへの入力では、録音・クラウドへの送信・入力履歴への保存をしません。追加・削除は「保存」で反映します。"
    ) {
      ForEach($model.form.excludedAppRows) { $row in
        ExcludedAppRowView(model: model, row: $row, issues: model.issues(forRow: row.id)) {
          model.form.removeExcludedAppRow(id: row.id)
        }
        UtterCardDivider()
      }
      if model.form.excludedAppRows.isEmpty {
        SettingsPlainRow {
          Text("除外アプリはありません。").foregroundStyle(UtterTheme.windowSecondaryText)
        }
        UtterCardDivider()
      }
      SettingsPlainRow {
        Button("bundle ID で追加") { model.form.addExcludedAppRow() }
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
