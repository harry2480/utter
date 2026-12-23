import Foundation
import Observation
import UtterAI
import UtterCore
import UtterPersistence

/// メニューバーのメニューの状態の表示と、よく変える設定の切り替え（#197, TXT-01, AI-03, AC-06, CTX-01）。
///
/// 文体（整形モード）・整形の実行先は、設定画面と同じ `AppSettingsStore` に保存する。
/// 入力モード・認識モデルの状態・今月の推定費用はメニューに出さず、設定画面で扱う（メニューを細くする）。
/// 保存は保存先の最新の値を基準にし、メニューで変える項目だけを書き換える（ほかの画面で変えた同意などを残す）。
/// 設定画面などで保存された値は `reload()` で読み直す（UserDefaults の変更の通知で呼ぶ）。
/// 整形の実行先の選択肢と選べるかは、設定画面と同じ `RefinementProviderChoice` に従う。
/// 選んでも、送るかは送る直前に同意・API キー（またはサインイン）・予算で決める（`SessionRefinementPipeline`）。
/// 同意のない送信先を選んだときは、同意の画面へ案内する（`ProviderSelection.consentRequired`）。ここで同意は変えない。
@MainActor
@Observable
final class MenuBarModel {
  /// 整形の実行先を選んだ結果
  enum ProviderSelection: Equatable {
    /// 保存した。送信先なら送信の同意もある
    case saved
    /// 保存したが、送信の同意がない。同意の画面へ案内する（同意がない間は送らない, AC-06）
    case consentRequired
    /// 保存できなかった
    case saveFailed
  }

  /// 前面のアプリ（CTX-01）。メニューに自動スタイルを出すためだけに使い、保存・送信しない
  struct FrontmostApp: Equatable, Sendable {
    let bundleID: String?
    let name: String
  }

  /// 最後に読み込んだ・保存した設定
  private(set) var settings: AppSettings
  /// 前面のアプリ。分からなければ `nil`
  private(set) var frontmostApp: FrontmostApp?
  /// 直前のメニューからの保存に失敗したか
  private(set) var saveFailed = false

  private let store: AppSettingsStore

  /// - Parameter store: 設定の保存先。設定画面と同じ保存先を渡す
  init(store: AppSettingsStore) {
    self.store = store
    settings = store.load()
  }

  // MARK: 読み直し

  /// 保存済みの値を読み直す。変わったら `true`
  @discardableResult
  func reload() -> Bool {
    let latest = store.load()
    guard latest != settings else { return false }
    settings = latest
    return true
  }

  /// 前面のアプリを置き換える
  func updateFrontmostApp(_ app: FrontmostApp?) {
    frontmostApp = app
  }

  // MARK: 文体（TXT-01, CTX-01）

  /// 文体（整形モード）を保存する。保存できたら `true`
  @discardableResult
  func select(refinementMode: RefinementModeSetting) -> Bool {
    update { $0.refinementMode = refinementMode }
  }

  /// 前面のアプリに使う自動スタイル（CTX-01）。サイト別の上書き（CTX-02）は録音のときに判定するため、ここでは使わない
  func autoStyle(forBundleID bundleID: String?) -> RefinementStyle {
    settings.contextStyleResolver.style(forBundleID: bundleID)
  }

  // MARK: 整形の実行先（AI-01, AI-03, AC-06）

  /// 保存済みの整形の実行先
  var provider: RefinementProviderChoice {
    RefinementProviderChoice(
      engine: settings.refinementEngine, cloudProvider: settings.cloudRefinementProvider)
  }

  /// 整形の実行先を保存する。保存の内容は設定画面（`SettingsForm.applied(to:)`）と同じ。
  ///
  /// Local Basic を選んだときはクラウドの送信先を変えない。同意は変えず、同意がなければ `consentRequired` を返す
  func select(provider choice: RefinementProviderChoice) -> ProviderSelection {
    let saved = update {
      $0.refinementEngine = choice.engine
      if let cloudProvider = choice.cloudProvider {
        $0.cloudRefinementProvider = cloudProvider
      }
    }
    guard saved else { return .saveFailed }
    return hasConsent(for: choice) ? .saved : .consentRequired
  }

  /// 送信の同意があるか。文字を送らない選択肢は `true`
  func hasConsent(for choice: RefinementProviderChoice) -> Bool {
    guard let transmission = Self.transmission(of: choice) else { return true }
    return settings.consentState.allows(transmission)
  }

  /// 選択肢が文字を送る送信（同意の対象）。文字を送らない選択肢は `nil`
  static func transmission(of choice: RefinementProviderChoice) -> CloudTransmission? {
    switch choice {
    case .localBasic: nil
    case .claude: .textRefinement(.claude)
    // どちらの方式も OpenAI へ送るため、同意は同じ送信先として扱う
    case .chatGPTSignIn, .openAIAPIKey: .textRefinement(.chatGPT)
    }
  }

  /// 文字を外へ送る選択肢か
  static func sendsText(_ choice: RefinementProviderChoice) -> Bool {
    transmission(of: choice) != nil
  }

  /// 選択中の整形の実行先の注記。出さないときは `nil`（`providerNote(_:hasConsent:)`）
  var providerNote: String? {
    Self.providerNote(provider, hasConsent: hasConsent(for: provider))
  }

  // MARK: 保存

  /// 保存先の最新の値に `change` を反映して保存する。保存できたら `true`
  private func update(_ change: (inout AppSettings) -> Void) -> Bool {
    var latest = store.load()
    change(&latest)
    do {
      try store.save(latest)
    } catch {
      settings = store.load()
      saveFailed = true
      return false
    }
    settings = latest
    saveFailed = false
    return true
  }
}

// MARK: - メニューの文言

extension MenuBarModel {
  /// メニューバーのアイコン（アセットカタログの画像の名前, #307）。くまの顔で、録音中だけ別の絵にする。
  /// macOS には「待機」の表示がないため、録音中以外（認識中・整形中・失敗など）はふだんのアイコンのまま
  static func menuBarIconName(_ phase: SessionPhase) -> String {
    phase == .recording ? "MenuBarBearRecording" : "MenuBarBear"
  }

  /// メニューバーのアイコンの読み上げの値（#307）。見た目と同じく、録音中だけ伝える
  static func menuBarIconAccessibilityValue(_ phase: SessionPhase) -> String {
    phase == .recording ? "録音中" : ""
  }

  /// 「View on GitHub」で開くリポジトリ（#307）。ブラウザで開くだけで、アプリからは通信しない
  static let repositoryURL = URL(string: "https://github.com/harry2480/utter")

  /// セッションの状態
  static func phaseTitle(_ phase: SessionPhase) -> String {
    switch phase {
    case .idle: "待機中"
    case .recording: "録音中"
    case .recognizing: "文字にしています"
    case .refining: "文章を整えています"
    case .inserting: "入力しています"
    case .error(let failure): failureTitle(failure)
    }
  }

  private static func failureTitle(_ failure: SessionFailure) -> String {
    switch failure {
    case .recording: "録音できませんでした"
    case .recognition: "文字にできませんでした"
    case .refinement: "文章を整えられませんでした"
    case .insertion: "入力できませんでした"
    }
  }

  /// 文体の短い名前（メニューの見出し）
  static func refinementModeName(_ mode: RefinementModeSetting) -> String {
    switch mode {
    case .raw: "そのまま"
    case .natural: "自然に"
    case .structured: "整理して"
    }
  }

  /// 文章を整える場所の短い名前（メニューのポップアップの項目名）。
  ///
  /// メニューの幅に収めるため、送信の有無・同意の要否は項目名に添えず、`providerNote` で選択中の実行先についてだけ示す
  static func providerName(_ choice: RefinementProviderChoice) -> String {
    switch choice {
    case .localBasic: "この Mac の中"
    case .claude: "Claude"
    case .chatGPTSignIn: "ChatGPT"
    case .openAIAPIKey: "ChatGPT（API キー）"
    }
  }

  /// 選択中の整形の実行先の注記（AC-06）。
  ///
  /// 文字を送らない実行先（Local Basic）は `nil`（出さない）。送信先で同意があれば送信先を、同意がなければ同意が要ることを示す
  static func providerNote(_ choice: RefinementProviderChoice, hasConsent: Bool) -> String? {
    guard let destination = destinationName(choice) else { return nil }
    return hasConsent ? "文字を \(destination) へ送信します" : "送信には同意が必要です"
  }

  /// 文字の送信先の名前。文字を送らない選択肢は `nil`
  private static func destinationName(_ choice: RefinementProviderChoice) -> String? {
    switch choice {
    case .localBasic: nil
    case .claude: "Claude"
    case .chatGPTSignIn: "ChatGPT"
    case .openAIAPIKey: "OpenAI"
    }
  }
}
