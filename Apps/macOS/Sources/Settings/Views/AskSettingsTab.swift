import SwiftUI
import UtterPersistence

/// 設定画面の「気軽に聞く」タブ（2.9節, ASK-01・03・08, #446）。
///
/// 使うか・ショートカット・質問に使うモデル・スタイル区分を添えるか・履歴を残すかと期間を選ぶ。
/// 履歴をオフにするときは、残っている履歴を消すかをその場で選ぶ（ASK-08）。
/// 送るには同意の画面での「Claude への質問」への同意と Claude API キーが要るため、同意の画面への導線と案内を出す。
/// 変更はすぐに反映する。
struct AskSettingsTab: View {
  @Bindable var model: SettingsModel
  @Environment(\.openWindow) private var openWindow
  @State private var confirmsDisablingHistory = false

  /// 聞くのショートカットの説明
  static let shortcutCaption = [
    "録音・Edit Mode・翻訳とは別のキーを割り当てます。未割り当ての間は聞くパネルを開きません。",
    "Fn（地球儀キー）＋英字・数字（Fn＋J など）も割り当てられます（アクセシビリティの許可が要ります）。",
    "押すと画面の上の中央に聞くパネルを開き、すぐ質問を打てます。前面のアプリで文を選んでいれば、その文を添えて開きます（送るのは質問を送ったときだけで、添えた文は外せます）。",
    "開いている間にもう一度押すと閉じます。",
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

  /// オフにするときは、残っている履歴をどうするかを確かめてから変える
  private var keepsHistory: Binding<Bool> {
    Binding(
      get: { model.form.askHistoryEnabled },
      set: { isOn in
        if isOn {
          model.form.askHistoryEnabled = true
        } else {
          confirmsDisablingHistory = true
        }
      })
  }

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
          SettingsTextField(model: model, placeholder: "整形用モデル名を使う", text: $model.form.askModel)
            .settingsField(width: 240)
        }
        UtterCardDivider()
        UtterToggleRow(
          title: "前面のアプリのスタイル区分を添える",
          detail: "アプリ別の設定のスタイル区分（ビジネスなど）を、回答の言葉づかいの参考として送ります。アプリの名前は送りません。",
          isOn: $model.form.askUsesAppStyle)
      }
      SettingsCardSection(title: "履歴", footer: Self.historyCaption) {
        UtterToggleRow(title: "質問の履歴を残す", isOn: keepsHistory)
          .disabled(model.askHistoryRemovalState == .removing)
          .confirmationDialog("残っている質問の履歴を消しますか？", isPresented: $confirmsDisablingHistory) {
            Button("履歴を消してオフにする", role: .destructive) {
              model.disableAskHistory(removingHistory: true)
            }
            Button("履歴を残してオフにする") { model.disableAskHistory(removingHistory: false) }
            Button("キャンセル", role: .cancel) {}
          } message: {
            Text("消した履歴は元に戻せません。")
          }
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
      }
      SettingsCardSection(title: "送信", footer: Self.sendingCaption) {
        UtterSettingRow(title: "クラウドへの送信の同意") {
          Button("同意の画面を開く…") { openWindow(id: ConsentSettingsScene.windowID) }
        }
      }
    }
  }
}
