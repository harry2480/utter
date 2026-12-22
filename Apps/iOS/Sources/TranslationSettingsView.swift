import SwiftUI
import UtterAI
import UtterPersistence
import UtterText
import UtteriOSKit

/// 設定の「翻訳」（iTRN-16）。訳す先の既定・調整の値・キーフレーズ・履歴・送信の同意への導線・共有から翻訳の案内を置く。
/// 値は翻訳のタブと同じものを読み書きする。気軽に聞く（macOS だけ）の項目は置かない
struct TranslationSettingsView: View {
  let model: TranslationScreenModel
  let consentSettings: ConsentSettingsModel
  @State private var isConfirmingRemoveAll = false

  var body: some View {
    Form {
      Section {
        Picker(
          "訳す先の既定",
          selection: Binding(
            get: { model.defaultTarget }, set: { $0.map(model.setDefaultTarget) })
        ) {
          if model.defaultTarget == nil {
            Text("原文の言語から決める").tag(TextLanguage?.none)
          }
          ForEach(TranslationScreenText.languageChoices, id: \.self) { language in
            Text(TranslationScreenText.name(of: language)).tag(Optional(language))
          }
        }
      } footer: {
        Text("翻訳のタブの上で訳す先を選び直すと、この値も変わります。")
      }
      Section("調整") {
        Picker(
          "AIモデル", selection: Binding(get: { model.modelTier }, set: { model.setModelTier($0) })
        ) {
          ForEach(TranslationModelTier.allCases, id: \.self) { tier in
            Text(TranslationScreenText.name(of: tier)).tag(tier)
          }
        }
        Picker(
          "翻訳スタイル", selection: Binding(get: { model.style }, set: { model.setStyle($0) })
        ) {
          ForEach(TranslationStyleChoice.allCases, id: \.self) { style in
            Text(TranslationScreenText.name(of: style)).tag(style)
          }
        }
        Picker(
          "ヨミガナ", selection: Binding(get: { model.reading }, set: { model.setReading($0) })
        ) {
          ForEach(TranslationReadingChoice.allCases, id: \.self) { reading in
            Text(TranslationScreenText.name(of: reading)).tag(reading)
          }
        }
        Toggle(
          "キーフレーズを出す",
          isOn: Binding(get: { model.showsKeyPhrases }, set: { model.setShowsKeyPhrases($0) }))
      }
      Section {
        Toggle(
          "翻訳の履歴を残す",
          isOn: Binding(get: { model.historyEnabled }, set: { model.setHistoryEnabled($0) }))
        Picker(
          "保持期間",
          selection: Binding(
            get: { model.historyRetention }, set: { model.setHistoryRetention($0) })
        ) {
          ForEach(AskHistoryRetention.allCases, id: \.self) { retention in
            Text("\(retention.days)日").tag(retention)
          }
        }
        .disabled(!model.historyEnabled)
        Button("履歴をすべて削除", role: .destructive) { isConfirmingRemoveAll = true }
      } header: {
        Text("翻訳の履歴")
      } footer: {
        Text(
          "訳し終えた原文・訳案・解説・キーフレーズ・続きの質問を、この iPhone の中だけに保存します。同期・送信はしません。オフにしても、残っている履歴は自動では消えません。")
      }
      Section {
        NavigationLink("送信の同意") {
          ConsentSettingsView(model: consentSettings)
        }
      } footer: {
        Text("翻訳は「翻訳」の行に同意したときだけ Claude へ送ります。")
      }
      Section("共有から翻訳") {
        Text(
          "ほかのアプリで文を選んで共有し、「utter で翻訳」を選ぶと、翻訳のタブの入力欄に入ります（自動では送りません）。共有のシートに出ないときは、共有のシートの「その他」から追加してください。"
        )
        .font(.system(size: 14))
      }
    }
    .utterListStyle()
    .navigationTitle("翻訳の設定")
    .navigationBarTitleDisplayMode(.inline)
    .confirmationDialog(
      "翻訳の履歴をすべて削除しますか？", isPresented: $isConfirmingRemoveAll, titleVisibility: .visible
    ) {
      Button("すべて削除", role: .destructive) {
        Task { await model.removeAllHistory() }
      }
    } message: {
      Text("削除した履歴は元に戻せません。")
    }
  }
}
