import SwiftUI
import UtterPersistence

/// 設定画面の「プライバシー」タブ（7章, AC-06, AC-10, CTX-03, #199）。
///
/// 送らないもの（利用状況・ウインドウ名・入力欄にすでにある文・URL）と、声を処理する場所を示し、
/// 異常終了で残った音声の保存期限を選ぶ。ウインドウ名・入力欄の文・URL を送る選択肢は設けない（CTX-03）。
/// 送信の許可は「AIと料金」で変える。
/// 見出し・カード・設定の行・トグルの行は本体ウィンドウの共通部品で出す（#334）。
struct PrivacySettingsTab: View {
  @Bindable var model: SettingsModel
  let navigation: SettingsNavigation

  /// 保存期限の選択肢（時間）。保存値が選択肢にないときは、その値も並べる
  private static let standardRetentionChoices = [1, 6, 12, 24, 48, 72, 168]

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "外へ送るもの") {
        UtterValueRow(
          title: "アプリの利用状況", value: "送りません")
        UtterCardDivider()
        UtterValueRow(title: "音声", detail: voiceProcessingCaption, value: voiceProcessingLabel)
        UtterCardDivider()
        UtterValueRow(title: "話した文", detail: Self.contextCaption, value: "許可したときだけ")
        UtterCardDivider()
        UtterValueRow(
          title: "翻訳・質問・声で編集", detail: Self.requestCaption, value: "許可したときだけ")
        UtterCardDivider()
        UtterSettingRow(title: "送信の許可") {
          Button("許可を見直す", action: { navigation.show(.ai) })
        }
      }
      SettingsCardSection(title: "途中で止まったときの音声", footer: Self.retentionCaption) {
        UtterSettingRow(title: "保存期限") {
          Picker("保存期限", selection: $model.form.temporaryAudioRetentionHours) {
            ForEach(retentionChoices, id: \.self) { Text(Self.label(hours: $0)).tag($0) }
          }
          .labelsHidden()
          .fixedSize()
        }
      }
      SettingsCardSection(title: "使用量", footer: Self.statisticsCaption) {
        UtterToggleRow(title: "使用量を記録する", isOn: $model.form.usageStatisticsEnabled)
        UtterCardDivider()
        UtterSettingRow(title: "記録した使用量") {
          Button("消す…", role: .destructive) { confirmsStatisticsRemoval = true }
            .disabled(model.usageStatisticsRemoval == .removing)
        }
        switch model.usageStatisticsRemoval {
        case .removed: SettingsCaption("使用量の記録を消しました。")
        case .failed: SettingsErrorText("使用量の記録を消せませんでした。")
        case .idle, .removing: EmptyView()
        }
      }
      SettingsCardSection(title: "履歴") {
        UtterSettingRow(
          title: "翻訳の履歴",
          detail: model.form.translationHistoryEnabled
            ? "\(model.form.translationHistoryRetention.days) 日残します" : Self.historyOffCaption
        ) {
          Button("設定を開く") { navigation.show(.translation) }
        }
        UtterCardDivider()
        UtterSettingRow(
          title: "質問の履歴",
          detail: model.form.askHistoryEnabled
            ? "\(model.form.askHistoryRetention.days) 日残します" : Self.historyOffCaption
        ) {
          Button("設定を開く") { navigation.show(.ask) }
        }
      }
    }
    .confirmationDialog(
      "使用量の記録を消しますか？", isPresented: $confirmsStatisticsRemoval
    ) {
      Button("消す", role: .destructive) {
        Task { await model.removeAllUsageStatistics() }
      }
    } message: {
      Text("記録した回数・時間・文字数・トークン数・推定費用をすべて消します。元に戻せません。月の上限の判定に使う今月の推定費用の合計は消えません。")
    }
  }

  /// 「記録した使用量」の「消す…」の確認を出しているか
  @State private var confirmsStatisticsRemoval = false

  /// AI-08: 統計に残すもの・残さないもの
  static let statisticsCaption = [
    "回数・録音の時間・文字数・トークン数・推定費用だけを、この Mac にだけ残します（13か月より古いものは消します）。",
    "話した内容・音声・入力先は残さず、外部へも送りません。推定費用は実際の請求額ではありません。",
  ].joined()

  /// 履歴をオフにしているときの説明。オフにしても前の履歴は自動では消えない（TRN-12, ASK-08）
  static let historyOffCaption = "新しくは残しません。前の履歴は、消すまで残ります。期限を過ぎたものは、次の起動で消えます。"

  /// AC-06, CTX-03: 翻訳・質問・声で編集で送るもの
  static let requestCaption =
    "使ったときに、訳す文・質問と添えた文・選んだ文と編集の指示などを Claude へ送ります。"

  /// CTX-03: 整えるときに送るもの・送らないもの
  static let contextCaption = [
    "クラウドで整えるときに、整える文と、文体の区分・辞書の語だけを送ります。",
    "ウインドウ名・入力欄にすでにある文・URL（サイトのホスト名を含む）は送りません。",
  ].joined()

  /// 7章, AC-10: 一時音声の保存期限
  static let retentionCaption = [
    "処理を終える前に utter が止まったときに残った音声は、この Mac にだけ保存し、次の起動時に復旧するか尋ねます。",
    "保存期限を過ぎた音声は起動時に削除します。変更は次の起動から使います。",
  ].joined()

  /// 声を処理する場所。クラウド音声認識（MVP 外、既定は無効）を選んでいるときは、そう示す
  private var voiceProcessingLabel: String {
    model.form.cloudSpeechRecognitionEnabled ? "クラウド音声認識（OpenAI）を選んでいます" : "この Mac の中だけ"
  }

  private var voiceProcessingCaption: String {
    if model.form.cloudSpeechRecognitionEnabled {
      return "同意と OpenAI API キーがそろったときだけ、録音した音声を OpenAI へ送ります（「音声入力」タブで変えられます）。"
    }
    return "録音した音声はこの Mac の中で認識し、Mac の外に送りません。"
  }

  private var retentionChoices: [Int] {
    let current = model.form.temporaryAudioRetentionHours
    let choices = Self.standardRetentionChoices
    return choices.contains(current) ? choices : (choices + [current]).sorted()
  }

  private static func label(hours: Int) -> String {
    hours.isMultiple(of: 24) ? "\(hours / 24)日（\(hours)時間）" : "\(hours)時間"
  }
}
