import SwiftUI
import UtterAI
import UtterPersistence
import UtterSpeech

/// 設定画面の状態一式（#324）。
///
/// 設定のウィンドウ（`Settings` シーン, ⌘,）と本体ウィンドウの「設定」で同じものを共有し、
/// 2つの画面の入力・保存・Keychain の状態が食い違わないようにする（片方で保存した値を、もう片方の古い入力で戻さない）
@MainActor
final class SettingsModels {
  let model: SettingsModel
  /// 「整形の実行先と費用」タブの Claude API キーの状態（AC-12）
  let apiKeyModel: APIKeySettingsModel
  /// OpenAI API キーの状態（クラウド STT, #188 と整形の OpenAI API キー方式, #58 で共用）
  let openAIAPIKeyModel: APIKeySettingsModel
  /// 「整形の実行先と費用」タブの Sign in with ChatGPT の状態（#50）
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// 「認識モデルと省電力」タブのモデルの取得状態。OS が管理するモデルを使うエンジンを選んだときだけ（PERM-03）
  let speechModel: SpeechModelSettingsModel?
  let sttEngine: STTEngineKind?
  /// 選んでいるタブ。本体ウィンドウのスタイル画面と共有する（#316）
  let navigation: SettingsNavigation

  /// - Parameters:
  ///   - claudeAPIKeyStore: Claude API キーの保存先。整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - openAIAPIKeyStore: OpenAI API キーの保存先。クラウド STT（`CloudSpeechRecognitionPipeline`）と
  ///     整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - chatGPTAccount: Sign in with ChatGPT のアカウント。整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - database: アプリで1つだけ開くデータベース。推定費用の累計を読む（辞書・入力履歴と共有する）
  ///   - sttEngine: 使っている STT エンジン（`AppComposition.selectedEngine()`）。未選択なら `nil`
  ///   - navigation: 選んでいるタブ
  init(
    claudeAPIKeyStore: any APIKeyStore, openAIAPIKeyStore: any APIKeyStore,
    chatGPTAccount: ChatGPTAccountSession, database: AppDatabaseProvider,
    sttEngine: STTEngineKind?, navigation: SettingsNavigation
  ) {
    model = SettingsModel(
      store: AppSettingsStore(defaults: .standard),
      openUsageStore: { MonthlyUsageStore(database: try await database.database()) })
    apiKeyModel = APIKeySettingsModel(store: claudeAPIKeyStore)
    openAIAPIKeyModel = APIKeySettingsModel(store: openAIAPIKeyStore)
    // サインインは利用者の操作でだけ始める。作るだけではネットワークを使わない
    self.chatGPTAccount = ChatGPTAccountSettingsModel(
      session: chatGPTAccount, server: NetworkLoopbackServer(), browser: WorkspaceBrowser())
    // 作るだけで、状態の確認はタブを開いたときにする（どちらもネットワークを使わない）
    speechModel = STTEngineSetting.makeModelAssets(for: sttEngine).map {
      SpeechModelSettingsModel(assets: $0)
    }
    self.sttEngine = sttEngine
    self.navigation = navigation
  }
}

/// 設定画面（`Settings` シーン, ⌘,）。
///
/// 設定画面は1つの Settings シーンにまとめ、項目は設計の6つのタブで分ける（API キーは関係するタブの欄に置く）。
/// 状態は本体ウィンドウの「設定」（#324）と共有する
struct SettingsScene: Scene {
  let models: SettingsModels

  var body: some Scene {
    Settings {
      SettingsView(models: models, layout: .sidebar)
    }
  }
}

/// メニューの「設定…」
struct SettingsMenuItem: View {
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    // Dock に出ないアプリでは設定画面が前面に来ないため、先にアプリを前面にする
    Button("設定…") {
      bringToFront()
      openSettings()
    }
    .keyboardShortcut(",")
  }
}
