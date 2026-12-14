import SwiftUI
import UtterAI
import UtterPersistence
import UtterText

/// 設定画面の「翻訳」タブ（2.8節, TRN-01〜05, #441）。
///
/// 使うか・ショートカット・訳す先・表示するトーン・前面のアプリの文体を使うか・置き換えた後に閉じるか・
/// AI モデル・翻訳スタイル・ヨミガナ・Enter キーで送信（翻訳ウィンドウの調整パネルと同じ値, TRN-16）・履歴（TRN-12）を選ぶ。
/// 送るには同意の画面での「翻訳」への同意と Claude API キーが要るため、同意の画面への導線と案内を出す。
/// 変更は下の「保存」で反映する。
struct TranslationSettingsTab: View {
  @Bindable var model: SettingsModel
  @Environment(\.openWindow) private var openWindow

  /// 翻訳のショートカットの説明
  static let shortcutCaption = [
    "録音・Edit Mode とは別のキーを割り当てます。未割り当ての間は翻訳を始めません。",
    "Fn（地球儀キー）＋英字・数字（Fn＋J など）も割り当てられます（アクセシビリティの許可が要ります）。",
    "テキストを選んで押すと、翻訳ウィンドウを開いて訳します。開いている間にもう一度押すと閉じます。本体ウィンドウの「翻訳」からも開けます。",
  ].joined()

  /// 送るものと必要なものの説明（AC-06, CTX-03）
  static let sendingCaption = [
    "選択したテキスト（翻訳ウィンドウの下の入力欄に打った文を含む）と、訳す先・トーン・翻訳スタイル・前面のアプリの文体・辞書の語を Claude へ送ります。",
    "ウインドウ名・入力欄のほかの文・URL は送りません。",
    "送るには、同意の画面で「翻訳」への同意と、「整形の実行先と費用」タブで Claude API キーの保存が要ります。月次予算を設定しているときは、上限に収まるときだけ送ります。",
  ].joined()

  /// 調整パネルと同じ値の説明（TRN-16）
  static let adjustCaption =
    "翻訳ウィンドウの下の入力欄の左にある調整パネルと同じ値です。変えた値は次の翻訳から使い、いま出ている訳案は変わりません。"

  /// 高精度のモデル名の説明（TRN-16）
  static let accurateModelCaption = [
    "「高精度」で使う Claude のモデル名です。空にすると既定（\(TranslationPreferences.defaultAccurateModel)）に戻します。",
    "「高速」は整形用モデル名（「整形の実行先と費用」タブ）と同じモデルです。",
    "高精度は応答が遅く、費用が増える想定です。月次予算を設定しているときは、単価表にこのモデルの単価が要ります。",
  ].joined()

  /// 履歴の説明（TRN-12）
  static let historyCaption = [
    "訳した原文と訳案を、この Mac の中だけに保存し、翻訳ウィンドウの左の一覧から開き直せます（開き直した訳はコピーだけ使えます）。",
    "同期・送信はしません。残す期間を過ぎた履歴は自動で消します。",
    "パスワード欄・機密アプリ・除外アプリで始めた翻訳は残しません。オフにしても残っている履歴は消えないため、消すときは「履歴を消す」を押してください。",
  ].joined()

  /// 「@」の状況の説明（TRN-06, CTX-03）
  static let situationCaption = [
    "翻訳パネルで「@」を打つと、相手・場面などの状況を足して訳し直せます。打った状況は、あなた自身の指示として Claude へ送ります。",
    "直近に使った状況は\(TranslationPreferences.maxRecentSituations)件までこの Mac にだけ保存し、候補に出します。",
    "パスワード欄・機密アプリ・除外アプリで始めた翻訳では保存しません。",
  ].joined()

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "翻訳") {
        UtterToggleRow(
          title: "翻訳を使う", detail: "オフの間はショートカットを登録せず、メニューにも出しません。",
          isOn: $model.form.translationEnabled)
        UtterCardDivider()
        RecordingShortcutRow(
          model: model, title: "翻訳のショートカット", shortcut: \.translationShortcut,
          issueKinds: [.translationShortcut, .translationShortcutConflict],
          acceptsModifierOnly: false, caption: Self.shortcutCaption)
      }
      SettingsCardSection(title: "訳す先") {
        languageRow(
          title: "訳す先の既定", detail: "原文が日本語以外のときに訳す言語です。パネルで別の言語を選ぶと、次からはその言語にします。",
          selection: $model.form.translationDefaultTarget)
        UtterCardDivider()
        languageRow(
          title: "日本語を選んだときの訳す先", detail: "原文が日本語のときに訳す言語です。",
          selection: $model.form.translationTargetForJapanese)
      }
      SettingsCardSection(title: "訳案") {
        UtterSettingRow(title: "表示するトーン", detail: "選んだトーンの訳案を、この順に出します。") {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(TranslationTone.allCases, id: \.self) { tone in
              Toggle(TranslationMessage.name(of: tone), isOn: toneBinding(tone))
            }
          }
        }
        IssueText(issues: model.issues(in: [.translationTonesEmpty]))
        UtterCardDivider()
        UtterToggleRow(
          title: "前面のアプリの文体を使う",
          detail: "アプリ別の設定のスタイル区分（ビジネスなど）を、訳案の言葉づかいの参考として送ります。",
          isOn: $model.form.translationUsesAppStyle)
        UtterCardDivider()
        UtterToggleRow(
          title: "置き換えた後にパネルを閉じる",
          detail: "オフにすると、置き換えた後もパネルを開いたままにし、別の訳案で置き換え直したり元に戻したりできます。",
          isOn: $model.form.translationClosesAfterReplace)
        UtterCardDivider()
        UtterToggleRow(
          title: "キーフレーズを出す",
          detail: "語ごとの意味・例文・類語を訳案の下に出します。訳案と同じ1回の応答に含めます（応答が長くなるぶん費用が少し増えます）。",
          isOn: $model.form.translationShowsKeyPhrases)
      }
      SettingsCardSection(title: "調整", footer: Self.adjustCaption) {
        UtterSettingRow(title: "AIモデル", detail: "「高精度」は費用が増える想定です。") {
          Picker("AIモデル", selection: $model.form.translationModelTier) {
            ForEach(TranslationModelTier.allCases, id: \.self) { tier in
              Text(TranslationMessage.name(of: tier)).tag(tier)
            }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterSettingRow(title: "高精度のモデル名", detail: Self.accurateModelCaption) {
          TextField(
            TranslationPreferences.defaultAccurateModel,
            text: $model.form.translationAccurateModel
          )
          .frame(width: 200)
        }
        if model.form.notices.contains(.translationAccurateModelNotInPriceTable) {
          SettingsErrorText(SettingsNotice.translationAccurateModelNotInPriceTable.message)
        }
        UtterCardDivider()
        UtterSettingRow(
          title: "センシティブ用モデル",
          detail: TranslationAdjustPanel.sensitiveModelDescription + "呼ぶモデルが決まっていないため、まだ選べません。"
        ) {
          Text("準備中")
            .foregroundStyle(.secondary)
        }
        UtterCardDivider()
        UtterSettingRow(title: "翻訳スタイル", detail: "直訳か自然か。どのトーンの訳案にも共通する訳し方です。") {
          Picker("翻訳スタイル", selection: $model.form.translationStyle) {
            ForEach(TranslationStyleChoice.allCases, id: \.self) { style in
              Text(TranslationMessage.name(of: style)).tag(style)
            }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterSettingRow(
          title: "ヨミガナ（読み仮名）",
          detail: "訳す先が日本語のとき、訳文の読みを訳案の下に出します。訳案と同じ1回の応答に含めます（応答が長くなるぶん費用が少し増えます）。置き換え・コピーには入れません。"
        ) {
          Picker("ヨミガナ", selection: $model.form.translationReading) {
            ForEach(TranslationReadingChoice.allCases, id: \.self) { reading in
              Text(TranslationMessage.name(of: reading)).tag(reading)
            }
          }
          .labelsHidden()
          .fixedSize()
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "Enter キーで送信",
          detail:
            "翻訳ウィンドウの下の入力欄で、Enter で訳し、Shift + Enter で改行します。オフのときは Enter が改行で、Shift + Enter で訳します。",
          isOn: $model.form.translationSendsOnEnter)
      }
      SettingsCardSection(title: "履歴", footer: Self.historyCaption) {
        UtterToggleRow(title: "翻訳の履歴を残す", isOn: $model.form.translationHistoryEnabled)
        if model.form.translationHistoryEnabled {
          UtterCardDivider()
          UtterSettingRow(title: "残す期間") {
            Picker("残す期間", selection: $model.form.translationHistoryRetention) {
              ForEach(AskHistoryRetention.allCases, id: \.self) { retention in
                Text("\(retention.days) 日").tag(retention)
              }
            }
            .labelsHidden()
            .fixedSize()
          }
        }
        UtterCardDivider()
        UtterSettingRow(title: "残っている履歴") {
          Button("履歴を消す", role: .destructive) {
            Task { await model.removeTranslationHistory() }
          }
          .disabled(model.translationHistoryRemovalState == .removing)
        }
        switch model.translationHistoryRemovalState {
        case .removing: SettingsCaption("履歴を消しています…")
        case .removed: SettingsCaption("履歴を消しました。")
        case .failed: SettingsErrorText("履歴を消せませんでした。もう一度「履歴を消す」を押してください。")
        case .idle: EmptyView()
        }
      }
      SettingsCardSection(title: "状況（@）", footer: Self.situationCaption) {
        UtterSettingRow(
          title: "直近に使った状況",
          detail: model.recentTranslationSituationCount == 0
            ? "保存している状況はありません。"
            : "\(model.recentTranslationSituationCount)件をこの Mac に保存しています。"
        ) {
          Button("消す") { model.clearRecentTranslationSituations() }
            .disabled(model.recentTranslationSituationCount == 0)
        }
        if model.recentTranslationSituationsClearFailed {
          SettingsErrorText("直近の状況を消せませんでした。もう一度「消す」を押してください。")
        }
      }
      SettingsCardSection(title: "送信", footer: Self.sendingCaption) {
        UtterSettingRow(title: "クラウドへの送信の同意") {
          Button("同意の画面を開く…") { openWindow(id: ConsentSettingsScene.windowID) }
        }
      }
    }
  }

  private func languageRow(title: String, detail: String, selection: Binding<String>)
    -> some View
  {
    UtterSettingRow(title: title, detail: detail) {
      Picker(title, selection: selection) {
        ForEach(Self.languageTags(including: selection.wrappedValue), id: \.self) { tag in
          Text(TranslationMessage.name(of: TextLanguage(rawValue: tag))).tag(tag)
        }
      }
      .labelsHidden()
      .fixedSize()
    }
  }

  private func toneBinding(_ tone: TranslationTone) -> Binding<Bool> {
    Binding(
      get: { model.form.translationTones.contains(tone.rawValue) },
      set: { isOn in
        if isOn {
          model.form.translationTones.insert(tone.rawValue)
        } else {
          model.form.translationTones.remove(tone.rawValue)
        }
      })
  }

  /// 訳す先の選択肢（言語タグ）。保存値が一覧にないときは、その値も並べる
  private static func languageTags(including current: String) -> [String] {
    let tags = TranslationMessage.languageChoices.map(\.rawValue)
    return tags.contains(current) ? tags : [current] + tags
  }
}
