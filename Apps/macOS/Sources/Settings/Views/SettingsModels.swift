import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtterSpeech

/// 設定画面の状態一式（#324）。
///
/// `UtterApp` が1つ持ち、本体ウィンドウの「設定」に出す（設定のウィンドウ・`Settings` シーンはなくした, #325）。
/// ウィンドウを閉じても入力の状態を持ち続け、開いたときに読み直す（`SettingsModel.screenAppeared()`）
@MainActor
final class SettingsModels {
  let model: SettingsModel
  /// 「AIと料金」タブの Claude API キーの状態（AC-12）
  let apiKeyModel: APIKeySettingsModel
  /// OpenAI API キーの状態（クラウド STT, #188 と整形の OpenAI API キー方式, #58 で共用）
  let openAIAPIKeyModel: APIKeySettingsModel
  /// 「AIと料金」タブの Sign in with ChatGPT の状態（#50）
  let chatGPTAccount: ChatGPTAccountSettingsModel
  /// 「一般」タブの「ログイン時に開く」の状態（WIN-06）
  let launchAtLogin: LaunchAtLoginSettingsModel
  /// 「音声入力」タブのモデルの取得状態。OS が管理するモデルを使うエンジンを選んだときだけ（PERM-03）
  let speechModel: SpeechModelSettingsModel?
  let sttEngine: STTEngineKind?
  /// 選んでいるタブ。本体ウィンドウのスタイル画面と共有する（#316）
  let navigation: SettingsNavigation
  /// 送信の許可（AC-06）。同意の画面と「AIと料金」のスイッチで共有する
  let consent: ConsentSettingsModel
  /// 「AIと料金」に出す使用量の統計（AI-08, #297）
  let usageStatistics: UsageStatisticsModel

  /// - Parameters:
  ///   - consentStore: 同意の保存先。整形・Edit Mode の送信（`AppComposition`）と同じものを渡す。
  ///     撤回の保存が同意の写し（`AppSettingsStore.consentMirror`）に届き、送る直前の確認に反映される（#347）
  ///   - claudeAPIKeyStore: Claude API キーの保存先。整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - openAIAPIKeyStore: OpenAI API キーの保存先。クラウド STT（`CloudSpeechRecognitionPipeline`）と
  ///     整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - chatGPTAccount: Sign in with ChatGPT のアカウント。整形（`SessionRefinementPipeline`）と同じものを渡す
  ///   - database: アプリで1つだけ開くデータベース。推定費用の累計を読む（辞書・入力履歴と共有する）
  ///   - usage: 使用量と費用の統計の記録の口。「統計を消す」に使う（送信・音声入力の記録と同じもの, AI-08）
  ///   - sttEngine: 使っている STT エンジン（`AppComposition.selectedEngine()`）。未選択なら `nil`
  ///   - navigation: 選んでいるタブ
  ///   - calendar: 統計の日の区切りに使う暦。記録の口（`usage`）に渡したのと同じもの
  ///   - askHistoryGate: 質問の履歴の全削除の世代。聞くの保存（`AskHistoryAccessor`）と同じものを渡す（ASK-08）
  ///   - translationHistoryGate: 翻訳の履歴の全削除の世代。翻訳の保存（`TranslationHistoryAccessor`）と同じものを渡す（TRN-12）
  init(
    consentStore: AppSettingsStore,
    claudeAPIKeyStore: any APIKeyStore, openAIAPIKeyStore: any APIKeyStore,
    chatGPTAccount: ChatGPTAccountSession, database: AppDatabaseProvider,
    usage: UsageEventRecorder,
    sttEngine: STTEngineKind?, navigation: SettingsNavigation, calendar: Calendar,
    askHistoryGate: InputHistoryRemovalGate,
    translationHistoryGate: InputHistoryRemovalGate = InputHistoryRemovalGate()
  ) {
    model = SettingsModel(
      store: AppSettingsStore(defaults: .standard),
      openUsageStore: { MonthlyUsageStore(database: try await database.database()) },
      // 統計を消しても、予算の判定に使う月の合計（monthlyUsage）は消さない（AI-08）
      removeUsageStatistics: { await usage.removeAll() },
      // 消せなくても設定はオフのまま（オフの間は保存も検索もしない）。設定画面で知らせ、もう一度消せるようにする
      removeAskHistory: {
        guard let opened = try? await database.database() else { return false }
        let store = AskHistoryStore(database: opened, removalGate: askHistoryGate)
        let removed = (try? await Task.detached { try store.removeAll() }.value) != nil
        // 消せなくても世代は進んでいる。聞くパネルが出している一覧を消させる
        NotificationCenter.default.post(name: .askHistoryRemovedAll, object: nil)
        return removed
      },
      removeTranslationHistory: {
        guard let opened = try? await database.database() else { return false }
        let store = TranslationHistoryStore(database: opened, removalGate: translationHistoryGate)
        let removed = (try? await Task.detached { try store.removeAll() }.value) != nil
        // 開いている翻訳ウィンドウの一覧を読み直させる
        NotificationCenter.default.post(name: .translationHistoryRemovedAll, object: nil)
        return removed
      },
      autosaveDelay: .milliseconds(300))
    consent = ConsentSettingsModel(
      controller: ConsentSettingsController(
        store: consentStore, additionalScopes: ConsentScreenState.macOSScopes))
    apiKeyModel = APIKeySettingsModel(store: claudeAPIKeyStore)
    openAIAPIKeyModel = APIKeySettingsModel(store: openAIAPIKeyStore)
    // サインインは利用者の操作でだけ始める。作るだけではネットワークを使わない
    self.chatGPTAccount = ChatGPTAccountSettingsModel(
      session: chatGPTAccount, server: NetworkLoopbackServer(), browser: WorkspaceBrowser())
    // 作るだけでは登録しない。状態はタブを開いたときに読む
    launchAtLogin = LaunchAtLoginSettingsModel(service: SystemLoginItemService())
    // 作るだけで、状態の確認はタブを開いたときにする（どちらもネットワークを使わない）
    speechModel = STTEngineSetting.makeModelAssets(for: sttEngine).map {
      SpeechModelSettingsModel(assets: $0)
    }
    self.sttEngine = sttEngine
    self.navigation = navigation
    usageStatistics = UsageStatisticsModel.standard(
      openDatabase: { try await database.database() }, calendar: calendar)
  }

  /// 使いみちごとに足りないもの（設定画面の案内）
  var readiness: CloudReadiness {
    CloudReadiness(
      claudeKey: apiKeyModel.status, openAIKey: openAIAPIKeyModel.status,
      chatGPT: chatGPTAccount.status, consent: consent.screen.consent,
      settings: model.effectiveSettings)
  }

  /// 案内に使う状態を読み直す（ネットワークを使わない）
  func refreshReadiness() async {
    apiKeyModel.refresh()
    openAIAPIKeyModel.refresh()
    consent.reload()
    await chatGPTAccount.refresh()
  }
}
