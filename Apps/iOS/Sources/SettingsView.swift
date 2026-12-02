import SwiftUI
import UtterAI
import UtterPersistence
import UtteriOSKit

/// 設定の入口（iOS-10）。音声認識・整形と予算・クラウド送信の同意・Claude API キー・入力履歴・使用量と費用の画面へ移る。
struct SettingsView: View {
  let refinementSettings: RefinementSettingsModel
  let consentSettings: ConsentSettingsModel
  let claudeAPIKeySettings: APIKeySettingsModel
  let speechEngine: SpeechEngineSelection
  /// 取得できるモデルがあるエンジンのときだけ
  let speechModel: SpeechModelSettingsModel?
  /// 入力履歴（iOS-HIST-01・03）
  let history: MainAppInputHistory
  /// 使用量と費用の統計（AI-08, #297）
  let usageStatistics: UsageStatisticsModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          NavigationLink("音声認識の設定") {
            SpeechSettingsView(engine: speechEngine, model: speechModel)
          }
        }
        Section {
          NavigationLink("整形と予算") {
            RefinementSettingsView(model: refinementSettings)
          }
          NavigationLink("クラウド送信の同意") {
            ConsentSettingsView(model: consentSettings)
          }
          NavigationLink("Claude API キー") {
            ClaudeAPIKeySettingsView(model: claudeAPIKeySettings)
          }
        } footer: {
          Text(
            "整形は Claude だけで行います。Claude への送信に同意し、API キーを保存すると使えます。月次予算は任意で、設定したときは単価表も必要になり、上限を超えないときだけ送ります。Claude で整形できないときは、入力せずに理由を知らせます。"
          )
        }
        Section {
          NavigationLink("入力履歴") {
            InputHistoryView(history: history)
          }
        } footer: {
          Text("履歴のオン・オフ（既定はオフ）・保存期間・全削除と、残した履歴の検索・コピー・削除ができます。")
        }
        Section {
          NavigationLink("使用量と費用") {
            UsageStatisticsView(statistics: usageStatistics, refinementSettings: refinementSettings)
          }
        } footer: {
          Text("推定費用の推移と内訳・回数・今月の予算の進みを見られます。統計はこの iPhone の中だけに記録します。")
        }
      }
      .utterListStyle()
      .navigationTitle("設定")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完了") { dismiss() }
        }
      }
    }
  }
}
