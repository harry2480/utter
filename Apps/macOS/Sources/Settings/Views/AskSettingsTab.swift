import SwiftUI
import UtterPersistence

/// 設定画面の「気軽に聞く」タブ（2.9節, ASK-01・03・08, #446）。
///
/// 使うか・ショートカット・質問に使うモデル・スタイル区分を添えるか・選択テキストを自動で添えるか・履歴を残すかと期間を選ぶ。
/// 履歴をオフにして保存するときは、残っている履歴を消すかを選べる（ASK-08）。
/// 送るには同意の画面での「Claude への質問」への同意と Claude API キーが要るため、同意の画面への導線と案内を出す。
/// 変更は下の「保存」で反映する。
struct AskSettingsTab: View {
  @Bindable var model: SettingsModel
  @Environment(\.openWindow) private var openWindow

  /// 聞くのショートカットの説明
  static let shortcutCaption = [
    "録音・Edit Mode・翻訳とは別のキーを割り当てます。未割り当ての間は聞くパネルを開きません。",
    "Fn（地球儀キー）＋英字・数字（Fn＋J など）も割り当てられます（アクセシビリティの許可が要ります）。",
    "押すと画面の上の中央に聞くパネルを開き、すぐ質問を打てます。開いている間にもう一度押すと閉じます。",
  ].joined()

  /// 送るものと必要なものの説明（AC-06, CTX-03）
  static let sendingCaption = [
    "パネルに打った質問と、添えると選んだ選択テキスト・クリップボード、同じ会話のこれまでのやり取り、スタイル区分を Claude へ送ります。",
    "前面のアプリの名前・ウインドウ名・入力欄のほかの文・URL は送りません。",
    "送るには、同意の画面で「Claude への質問」への同意と、「整形の実行先と費用」タブで Claude API キーの保存が要ります（整形に ChatGPT を使っているときも、質問には Claude API キーが要ります）。",
    "月次予算を設定しているときは、上限に収まるときだけ送ります。",
  ].joined()

  /// 履歴の説明（ASK-08）
  static let historyCaption =
    "オンにしたときだけ、質問と回答をこの Mac の中に保存します（同期しません）。期間を過ぎたものは自動で消します。パスワード欄・機密アプリ・除外アプリで送れなかったやり取りは残しません。"

  var body: some View {
    SettingsTabPage {
      SettingsCardSection(title: "気軽に聞く") {
        UtterToggleRow(
          title: "気軽に聞くを使う", detail: "オフの間はショートカットを登録せず、メニューにも出しません。",
          isOn: $model.form.askEnabled)
        UtterCardDivider()
        RecordingShortcutRow(
          model: model, title: "聞くパネルのショートカット", shortcut: \.askShortcut,
          issueKinds: [.askShortcut, .askShortcutConflict],
          acceptsModifierOnly: false, caption: Self.shortcutCaption)
      }
      SettingsCardSection(title: "質問") {
        UtterSettingRow(title: "質問に使うモデル", detail: "空欄なら、整形用モデル名（「整形の実行先と費用」タブ）を使います。") {
          TextField("整形用モデル名を使う", text: $model.form.askModel)
            .settingsField(width: 240)
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "前面のアプリのスタイル区分を添える",
          detail: "アプリ別の設定のスタイル区分（ビジネスなど）を、回答の言葉づかいの参考として送ります。アプリの名前は送りません。",
          isOn: $model.form.askUsesAppStyle)
        UtterCardDivider()
        UtterToggleRow(
          title: "選択テキストを自動で添える",
          detail: "オンにすると、パネルを開いたときに前面のアプリで選んでいるテキストを添えます。オフの間は、パネルの「選択テキストを添える」を押したときだけ読みます。",
          isOn: $model.form.askAttachesSelectionAutomatically)
      }
      SettingsCardSection(title: "履歴", footer: Self.historyCaption) {
        UtterToggleRow(title: "質問の履歴を残す", isOn: $model.form.askHistoryEnabled)
          .disabled(model.askHistoryRemovalState == .removing)
        IssueText(issues: model.issues(in: [.askHistoryRemoving]))
        switch model.askHistoryRemovalState {
        case .removing:
          SettingsCaption("残っている履歴を消しています…")
        case .failed:
          UtterCardDivider()
          UtterSettingRow(title: "残っている履歴") {
            Button("もう一度消す", role: .destructive) { model.retryAskHistoryRemoval() }
          }
          SettingsErrorText("残っている履歴を消せませんでした。履歴はオフのままです。")
        case .idle:
          EmptyView()
        }
        if model.form.askHistoryEnabled {
          UtterCardDivider()
          UtterSettingRow(title: "残す期間") {
            Picker("残す期間", selection: $model.form.askHistoryRetention) {
              ForEach(AskHistoryRetention.allCases, id: \.self) { retention in
                Text("\(retention.days) 日").tag(retention)
              }
            }
            .labelsHidden()
            .fixedSize()
          }
        }
        if model.isDisablingAskHistory {
          UtterCardDivider()
          UtterSettingRow(title: "残っている履歴", detail: "履歴をオフにして保存するときに、これまでの履歴をどうするかを選びます。") {
            Picker("残っている履歴", selection: $model.removesAskHistoryOnDisable) {
              Text("消す").tag(true)
              Text("残す").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
          }
        }
      }
      SettingsCardSection(title: "送信", footer: Self.sendingCaption) {
        UtterSettingRow(title: "クラウドへの送信の同意") {
          Button("同意の画面を開く…") { openWindow(id: ConsentSettingsScene.windowID) }
        }
      }
    }
  }
}
