import Foundation
import UtterCore
import UtterPersistence

/// 設定画面の入力中の値（2.1〜2.3節, 5章, 6章, 7章, AC-05, AC-12, REC-01）。
///
/// 数値・通貨・単価・bundle ID・サイトは文字列のまま持ち、保存するとき（`applying(to:)`）に項目ごとに検証する。
/// 検証に通らない項目は前の値のままにし、項目ごとの問題（`SettingsIssue`）を返す。
/// 画面が扱わない項目（同意状態・履歴）は保存の基準にした設定の値をそのまま残す。
///
/// 金額と分数は地域設定によらず、半角数字と小数点（`.`）だけを受け付ける（桁区切りは使わない）。
struct SettingsForm: Hashable, Sendable {
  /// 単価表の1行（AI-05）。100万トークンあたりの単価
  struct PriceRow: Hashable, Sendable, Identifiable {
    let id: Int
    var model: String
    var inputPerMillionTokens: String
    var outputPerMillionTokens: String

    /// すべて空の行は保存しない（追加したまま入力しなかった行）
    var isBlank: Bool {
      [model, inputPerMillionTokens, outputPerMillionTokens].allSatisfy {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      }
    }
  }

  /// アプリ別・サイト別のスタイル上書きの1行（CTX-02）。`key` は bundle ID またはサイト（ホスト名・URL）
  struct StyleOverrideRow: Hashable, Sendable, Identifiable {
    let id: Int
    var key: String
    var style: RefinementStyle

    /// キーが空の行は保存しない
    var isBlank: Bool {
      key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  /// 除外アプリの1行（7章, AC-12）
  struct ExcludedAppRow: Hashable, Sendable, Identifiable {
    let id: Int
    var bundleID: String

    /// 空の行は保存しない
    var isBlank: Bool {
      bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  // MARK: 録音・入力（2.1節, 2.2節, 6章）

  /// 録音ショートカット（REC-01）。未設定なら `nil`。画面の「記録」（`ShortcutRecorder`）で受け付けた組み合わせを入れる
  /// （修飾キー1つの単独は左右を含む, #390）
  var recordingShortcut: KeyCombination?
  /// Edit Mode を始めるショートカット（AC-14）。未割り当てなら `nil`（Edit Mode を使わない）。録音ショートカットとは別のキーにする
  var editModeShortcut: KeyCombination?
  var recordingTrigger: ShortcutTriggerMode
  /// 認識中・整形中にもう一度ショートカットを押したときの動作（REC-06）
  var pressWhileProcessing: ShortcutPressWhileProcessing
  /// セッション中の Esc でキャンセルするか（REC-01）。Esc の捕捉の capability（`ShortcutCapabilities`）が無効なら、オンにしても有効にならない
  var escapeCancelEnabled: Bool

  // MARK: 翻訳（2.8節, #441）

  /// 翻訳を使うか（TRN-01）。オフの間はショートカットもメニューの項目も出さない
  var translationEnabled: Bool
  /// 翻訳を始めるショートカット。未割り当てなら `nil`。録音・Edit Mode とは別のキーにする
  var translationShortcut: KeyCombination?
  /// 原文が日本語以外のときの訳す先（言語タグ）
  var translationDefaultTarget: String
  /// 原文が日本語のときの訳す先（言語タグ）
  var translationTargetForJapanese: String
  /// 前面のアプリの文体（スタイル区分）を使うか
  var translationUsesAppStyle: Bool
  /// 置き換えた後にパネルを閉じるか
  var translationClosesAfterReplace: Bool
  /// 訳案と同じ応答でキーフレーズを求めて出すか（TRN-15）
  var translationShowsKeyPhrases: Bool
  /// 訳した原文・訳案を端末に残すか（TRN-12）
  var translationHistoryEnabled: Bool
  /// 翻訳の履歴の保持期間
  var translationHistoryRetention: AskHistoryRetention
  /// 翻訳に使う AI モデル（高速・高精度, TRN-16）。翻訳ウィンドウの調整パネルと同じ値
  var translationModelTier: TranslationModelTier
  /// 「高精度」で使う Claude のモデル名（TRN-16）。空で保存すると既定に戻す
  var translationAccurateModel: String
  /// 翻訳スタイル（直訳・自然, TRN-16）
  var translationStyle: TranslationStyleChoice
  /// 日本語の訳文のヨミガナ（TRN-16）
  var translationReading: TranslationReadingChoice
  /// 翻訳ウィンドウの下の入力欄で Enter で送るか（TRN-16）
  var translationSendsOnEnter: Bool

  // MARK: 気軽に聞く（2.9節, #446）

  /// 気軽に聞くを使うか（ASK-01）。オフの間はショートカットもメニューの項目も出さない
  var askEnabled: Bool
  /// 聞くパネルを開くショートカット。未割り当てなら `nil`。録音・Edit Mode・翻訳とは別のキーにする
  var askShortcut: KeyCombination?
  /// 質問に使う Claude のモデル名。空なら整形用モデル名を使う
  var askModel: String
  /// 前面のアプリのスタイル区分を添えるか（送るのは区分だけ, CTX-03）
  var askUsesAppStyle: Bool
  /// 質問の履歴を端末に残すか（ASK-08）
  var askHistoryEnabled: Bool
  /// 履歴の保持期間
  var askHistoryRetention: AskHistoryRetention
  var inputMode: InputMode
  /// 「話しながら入れる」に変える前の「話した言葉を表示する」。戻したときに元へ直すために、画面を開いている間だけ覚える
  private var spokenWordsBeforeDirect = RememberedChoice()
  var hudPlacement: HUDPlacement
  var hudSize: HUDSize
  /// 録音の開始・停止・キャンセルで効果音を鳴らすか（REC-03）
  var sessionSoundsEnabled: Bool
  /// 録音の入力感度（REC-07）
  var inputSensitivity: InputSensitivity
  /// 最大録音時間（分, REC-05）。保存は秒（`AppSettings.maxRecordingDuration`）
  var maxRecordingMinutes: String
  var modelRetentionMode: ModelRetentionModeSetting
  var performanceRetentionAllowed: Bool

  // MARK: 音声認識（4章）

  /// 録音のセッションの音声認識にクラウド STT を使うか（#188, MVP 外）。既定は無効（ローカルのエンジン）
  var cloudSpeechRecognitionEnabled: Bool

  // MARK: 整形（2.3節, 5章）

  var provider: RefinementProviderChoice
  var refinementMode: RefinementModeSetting
  var refinementModel: String
  /// Sign in with ChatGPT の整形用モデル名（AI-07, #50）。サインインしたアカウントのモデル一覧から選ぶ。空は未選択
  var chatGPTRefinementModel: String
  /// OpenAI API キー方式の整形用モデル名（AI-07, #58）。利用者が入力する。空は未選択
  var openAIRefinementModel: String
  /// 失敗時にもう一方のクラウドで整形し直すか（AI-04）。切り替え先への送信の同意がなければ送らない（AC-06）
  var cloudRefinementFallbackEnabled: Bool
  /// 話した記号の名前を記号にする変換（TXT-05）を使うか
  var spokenSymbolConversionEnabled: Bool
  /// オフにした記号（`SpokenSymbol` の rawValue）。表から消えた記号の保存値も消さずに保存し直す
  var disabledSpokenSymbols: Set<String>

  // MARK: 予算と単価表（AI-04, AI-05）

  /// 月次予算の上限（円）。空欄なら上限なし（AI-04）。判定では自動で取った為替レートでドルに直す（AI-05 の macOS の例外）
  var budgetLimit: String
  /// 以前にドルなど円以外で保存した月次予算。円の欄に金額を入れるか、画面のボタンで消すまで、上限の判定に使い続ける
  private(set) var legacyBudget: MonthlyBudgetSetting?
  var priceUpdatedOn: CalendarDay?
  var priceRows: [PriceRow]

  // MARK: スタイル（CTX-01, CTX-02）

  var appStyleRows: [StyleOverrideRow]
  var siteIdentificationAllowed: Bool
  var siteStyleRows: [StyleOverrideRow]

  // MARK: 除外アプリ（7章, AC-12）

  /// 利用者が指定した除外アプリ。保存した順に並べる
  var excludedAppRows: [ExcludedAppRow]

  // MARK: プライバシー（7章, AC-10）

  /// 異常終了で残った一時音声の保持期限（時間）
  var temporaryAudioRetentionHours: Int
  /// 使用量と費用の統計を記録するか（AI-08）
  var usageStatisticsEnabled: Bool

  /// 読み込んだときの最大録音時間（秒）と、その表示。表示を変えずに保存したときは、分への丸めで値を変えない
  private let loadedMaxRecordingSeconds: Double
  private let loadedMaxRecordingMinutes: String

  /// 行の識別子の採番。画面の行を並べ替え・削除しても取り違えないよう、値ではなく識別子で行を指す
  private var nextRowID = 0

  /// 保存済みの設定から入力欄の値を作る
  init(settings: AppSettings) {
    recordingShortcut = settings.recordingShortcut
    editModeShortcut = settings.editModeShortcut
    recordingTrigger = settings.recordingTrigger
    pressWhileProcessing = settings.recordingPressWhileProcessing
    escapeCancelEnabled = settings.escapeCancelEnabled
    translationEnabled = settings.translationEnabled
    translationShortcut = settings.translationShortcut
    let translation = settings.translationPreferences
    translationDefaultTarget = translation.defaultTarget
    translationTargetForJapanese = translation.targetForJapanese
    translationUsesAppStyle = translation.usesAppStyle
    translationClosesAfterReplace = translation.closesAfterReplace
    translationShowsKeyPhrases = translation.showsKeyPhrases
    translationHistoryEnabled = translation.historyEnabled
    translationHistoryRetention = translation.historyRetention
    translationModelTier = translation.modelTier
    translationAccurateModel = translation.accurateModel
    translationStyle = translation.style
    translationReading = translation.reading
    translationSendsOnEnter = translation.sendsOnEnter
    askEnabled = settings.askEnabled
    askShortcut = settings.askShortcut
    askModel = settings.askPreferences.model ?? ""
    askUsesAppStyle = settings.askPreferences.usesAppStyle
    askHistoryEnabled = settings.askHistoryEnabled
    askHistoryRetention = settings.askHistoryRetention
    inputMode = settings.inputMode
    hudPlacement = settings.hudPlacement
    hudSize = settings.hudSize
    sessionSoundsEnabled = settings.sessionSoundsEnabled
    inputSensitivity = settings.inputSensitivity
    let minutes = Self.text(minutesOf: settings.maxRecordingDuration)
    maxRecordingMinutes = minutes
    loadedMaxRecordingSeconds = settings.maxRecordingDuration
    loadedMaxRecordingMinutes = minutes
    modelRetentionMode = settings.modelRetentionMode
    performanceRetentionAllowed = settings.performanceRetentionAllowed
    cloudSpeechRecognitionEnabled = settings.cloudSpeechRecognitionEnabled

    provider = RefinementProviderChoice(
      engine: settings.refinementEngine, cloudProvider: settings.cloudRefinementProvider)
    refinementMode = settings.refinementMode
    refinementModel = settings.refinementModel
    chatGPTRefinementModel = settings.chatGPTRefinementModel
    openAIRefinementModel = settings.openAIRefinementModel
    cloudRefinementFallbackEnabled = settings.cloudRefinementFallbackEnabled
    spokenSymbolConversionEnabled = settings.spokenSymbolConversionEnabled
    disabledSpokenSymbols = Set(settings.disabledSpokenSymbols)
    temporaryAudioRetentionHours = settings.temporaryAudioRetentionHours
    usageStatisticsEnabled = settings.usageStatisticsEnabled

    if let budget = settings.monthlyBudget, budget.currencyCode == CloudCostBridge.yenCode {
      budgetLimit = Self.text(amount: budget.limitAmount)
      legacyBudget = nil
    } else {
      budgetLimit = ""
      legacyBudget = settings.monthlyBudget
    }
    priceUpdatedOn = settings.priceTable.updatedOn
    priceRows = []
    appStyleRows = []
    siteIdentificationAllowed = settings.siteIdentificationAllowed
    siteStyleRows = []
    excludedAppRows = []

    for price in settings.priceTable.prices {
      priceRows.append(
        PriceRow(
          id: makeRowID(), model: price.model,
          inputPerMillionTokens: Self.text(amount: price.inputPerMillionTokens),
          outputPerMillionTokens: Self.text(amount: price.outputPerMillionTokens)))
    }
    for (bundleID, style) in settings.appStyleOverrides.sorted(by: { $0.key < $1.key }) {
      appStyleRows.append(StyleOverrideRow(id: makeRowID(), key: bundleID, style: style))
    }
    for (host, style) in settings.siteStyleOverrides.sorted(by: { $0.key < $1.key }) {
      siteStyleRows.append(StyleOverrideRow(id: makeRowID(), key: host, style: style))
    }
    for bundleID in settings.excludedApps {
      excludedAppRows.append(ExcludedAppRow(id: makeRowID(), bundleID: bundleID))
    }
  }

  // MARK: - 行の追加・削除

  mutating func addPriceRow() {
    priceRows.append(
      PriceRow(id: makeRowID(), model: "", inputPerMillionTokens: "", outputPerMillionTokens: ""))
  }

  mutating func removePriceRow(id: Int) {
    priceRows.removeAll { $0.id == id }
  }

  mutating func addAppStyleRow() {
    appStyleRows.append(StyleOverrideRow(id: makeRowID(), key: "", style: .standard))
  }

  mutating func removeAppStyleRow(id: Int) {
    appStyleRows.removeAll { $0.id == id }
  }

  mutating func addSiteStyleRow() {
    siteStyleRows.append(StyleOverrideRow(id: makeRowID(), key: "", style: .standard))
  }

  mutating func removeSiteStyleRow(id: Int) {
    siteStyleRows.removeAll { $0.id == id }
  }

  mutating func addExcludedAppRow() {
    excludedAppRows.append(ExcludedAppRow(id: makeRowID(), bundleID: ""))
  }

  /// 起動中のアプリなどから bundle ID を指定して追加する。bundle ID の形でない・すでに一覧にある
  /// （大文字・小文字の違いは同じアプリとみなす）ときは追加せず `false` を返す
  @discardableResult
  mutating func addExcludedApp(bundleID: String) -> Bool {
    let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isPlausibleBundleID(trimmed), !containsExcludedApp(trimmed) else { return false }
    excludedAppRows.append(ExcludedAppRow(id: makeRowID(), bundleID: trimmed))
    return true
  }

  mutating func removeExcludedAppRow(id: Int) {
    excludedAppRows.removeAll { $0.id == id }
  }

  /// 一覧に同じアプリ（大文字・小文字・前後の空白の違いを除く）があるか
  func containsExcludedApp(_ bundleID: String) -> Bool {
    let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return excludedAppRows.contains {
      $0.bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
    }
  }

  private mutating func makeRowID() -> Int {
    defer { nextRowID += 1 }
    return nextRowID
  }

  /// 画面に出す値が同じか（2.3節）。行の識別子と採番は比べない。
  /// 行を足して消しただけ・消した行を同じ内容で足し直しただけなら、同じ値とみなす
  func hasSameValues(as other: SettingsForm) -> Bool {
    withoutRowIdentity() == other.withoutRowIdentity()
  }

  /// 行の識別子を並び順に振り直し、採番を 0 にした写し。値だけを比べるために使う
  private func withoutRowIdentity() -> SettingsForm {
    var copy = self
    copy.nextRowID = 0
    copy.priceRows = priceRows.enumerated().map { index, row in
      PriceRow(
        id: index, model: row.model, inputPerMillionTokens: row.inputPerMillionTokens,
        outputPerMillionTokens: row.outputPerMillionTokens)
    }
    copy.appStyleRows = appStyleRows.enumerated().map { index, row in
      StyleOverrideRow(id: index, key: row.key, style: row.style)
    }
    copy.siteStyleRows = siteStyleRows.enumerated().map { index, row in
      StyleOverrideRow(id: index, key: row.key, style: row.style)
    }
    copy.excludedAppRows = excludedAppRows.enumerated().map { index, row in
      ExcludedAppRow(id: index, bundleID: row.bundleID)
    }
    return copy
  }

  // MARK: - 案内

  /// 入力中の値について、保存はできるが利用者に知らせる事柄。並びは画面に出す順
  var notices: [SettingsNotice] {
    var notices: [SettingsNotice] = []
    if modelRetentionMode == .performance, !performanceRetentionAllowed {
      notices.append(.performanceRetentionNotAllowed)
    }
    // トークン課金の送信先（Claude・OpenAI API キー方式）は予算と単価表で送るかを決める（AI-04, AI-05）
    let billedModel: String? =
      switch provider {
      case .claude: refinementModel
      case .openAIAPIKey: openAIRefinementModel
      case .localBasic, .chatGPTSignIn: nil
      }
    if let legacyBudget {
      notices.append(
        .legacyBudget(limit: legacyBudget.limitAmount, currencyCode: legacyBudget.currencyCode))
    }
    if let billedModel {
      // 以前の円以外の予算は、保存し直すまで判定に使われる。円の欄が空欄でも「上限なし」とは案内せず、単価表を確かめる
      if budgetLimit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, legacyBudget == nil {
        notices.append(.budgetNotSet)
      } else {
        let model = billedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = priceRows.contains {
          $0.model.trimmingCharacters(in: .whitespacesAndNewlines) == model
        }
        if !model.isEmpty, !listed {
          notices.append(.refinementModelNotInPriceTable)
        }
      }
    }
    // 翻訳の「高精度」は Claude へ別のモデル名で送る。予算を設定しているときは、単価表にそのモデルがないと送らない（AI-05, TRN-16）
    if translationModelTier == .accurate,
      !budgetLimit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || legacyBudget != nil
    {
      let model = TranslationPreferences.normalizedAccurateModel(translationAccurateModel)
      let listed = priceRows.contains {
        $0.model.trimmingCharacters(in: .whitespacesAndNewlines) == model
      }
      if !listed { notices.append(.translationAccurateModelNotInPriceTable) }
    }
    let chatGPTModel = chatGPTRefinementModel.trimmingCharacters(in: .whitespacesAndNewlines)
    if provider == .chatGPTSignIn, chatGPTModel.isEmpty {
      notices.append(.chatGPTModelNotSelected)
    }
    let openAIModel = openAIRefinementModel.trimmingCharacters(in: .whitespacesAndNewlines)
    if provider == .openAIAPIKey, openAIModel.isEmpty {
      notices.append(.openAIModelNotEntered)
    }
    return notices
  }

  /// 選んでいる録音の操作方式で、割り当てた修飾キー単独を使えない理由（#404）。
  ///
  /// 修飾キー単独の Push-to-talk は、押した時点で録音を始めるため、その修飾キーを含む有効なシステムのショートカットと重なると使えない
  /// （`docs/既知の制限.md`）。記録した後に操作方式を Push-to-talk に変えたときも、保存する前に設定画面で理由を出すために使う。
  /// システムのショートカットは変わり得るため保存は止めない（登録時に `GlobalShortcutController` が照合し、メニューにも理由を出す）。
  /// Fn 単独の Push-to-talk（`functionPushToTalk`）はシステムの状態によらず使えないため、ここで理由を出し、保存も止める（`applied(to:)`）
  /// - Parameter systemShortcuts: 有効なシステムのショートカット
  func recordingTriggerIssue(systemShortcuts: [ShortcutBinding]) -> ShortcutRecordingIssue? {
    guard let shortcut = recordingShortcut, shortcut.isModifierOnly else { return nil }
    let issue = ShortcutRecorder.issue(
      for: shortcut, systemShortcuts: systemShortcuts, modifierOnlyMode: recordingTrigger)
    switch issue {
    case .modifierOverlapsSystemShortcut, .functionPushToTalk: return issue
    default: return nil
    }
  }

  // MARK: - 検証と保存する値

  /// 入力を検証し、`base` に画面の項目を反映した設定を返す。
  /// 問題があれば、見つかった問題をすべて `SettingsValidationError` で投げる（一部だけを反映しない）
  func applied(to base: AppSettings) throws(SettingsValidationError) -> AppSettings {
    let (settings, issues) = applying(to: base)
    guard issues.isEmpty else { throw SettingsValidationError(issues: issues) }
    return settings
  }

  /// 以前に円以外で保存した月次予算を使うのをやめる（円の欄が空欄なら上限なしになる, AI-04）
  mutating func clearLegacyBudget() {
    legacyBudget = nil
  }

  /// `base` に画面の値を反映したものと、見つかった問題を返す。問題のある項目は `base` の値のままにする（直すまで前の値を使う, 2.3節）。
  /// `base` は保存先の最新の値にする（画面で扱わない項目をそのまま残すため）
  func applying(to base: AppSettings) -> (settings: AppSettings, issues: [SettingsIssue]) {
    var issues: [SettingsIssue] = []
    var settings = base

    // 記録で受け付けた組み合わせは通るが、保存済みの値が登録できない組み合わせのときに知らせる。
    // システムのショートカットは変わり得るため、ここでは照合しない（登録時に `GlobalShortcutController` が照合する）。
    // 修飾キー単独（#390）は、選んでいる録音の操作方式で割り当てられるかを見る（Fn 単独は Toggle だけ）
    if let shortcut = recordingShortcut,
      ShortcutRecorder.issue(
        for: shortcut, systemShortcuts: [], modifierOnlyMode: recordingTrigger) != nil
    {
      issues.append(.recordingShortcut)
    } else {
      settings.recordingShortcut = recordingShortcut
    }
    applyEditModeShortcut(to: &settings, issues: &issues)
    settings.recordingTrigger = recordingTrigger
    settings.recordingPressWhileProcessing = pressWhileProcessing
    // Esc の捕捉そのものは capability（#51）が有効なときだけ使う。ここでは選んだ値を保存するだけ
    settings.escapeCancelEnabled = escapeCancelEnabled
    applyTranslation(to: &settings, issues: &issues)
    applyAsk(to: &settings, issues: &issues)
    settings.inputMode = inputMode
    settings.hudPlacement = hudPlacement
    settings.hudSize = hudSize
    settings.sessionSoundsEnabled = sessionSoundsEnabled
    settings.inputSensitivity = inputSensitivity
    settings.modelRetentionMode = modelRetentionMode
    settings.performanceRetentionAllowed = performanceRetentionAllowed
    // 選んでも、送るかは同意・API キー・予算で送る直前に決める（AC-06）。ここでは同意を変えない
    settings.cloudSpeechRecognitionEnabled = cloudSpeechRecognitionEnabled
    if let seconds = maxRecordingDurationSeconds {
      settings.maxRecordingDuration = seconds
    } else {
      issues.append(.maxRecordingDuration)
    }
    // 範囲外の値は保存用の型が既定値に戻す。画面の選択肢は範囲の中だけ
    settings.temporaryAudioRetentionHours = temporaryAudioRetentionHours
    // オフにしても残っている統計は消さない（「統計を消す」で消す, AI-08）
    settings.usageStatisticsEnabled = usageStatisticsEnabled

    settings.refinementEngine = provider.engine
    // Local Basic を選んだときは送信先を変えない（次にクラウド AI を選んだときに前の送信先を使わないよう、
    // 画面ではクラウドの送信先を選ばせてから保存する）
    if let cloudProvider = provider.cloudProvider {
      settings.cloudRefinementProvider = cloudProvider
    }
    // 送るかはサインイン・同意・モデル名で送る直前に決める（AC-06）。空のままでも保存できる
    settings.chatGPTRefinementModel = chatGPTRefinementModel
    // 送るかは同意・API キー・予算・モデル名で送る直前に決める（AC-06, AI-04）。空のままでも保存できる
    settings.openAIRefinementModel = openAIRefinementModel
    // 切り替え先へ送るかは、その送信先への同意と条件で送る直前に決める（AC-06）。ここでは同意を変えない
    settings.cloudRefinementFallbackEnabled = cloudRefinementFallbackEnabled
    settings.refinementMode = refinementMode
    settings.spokenSymbolConversionEnabled = spokenSymbolConversionEnabled
    settings.disabledSpokenSymbols = Array(disabledSpokenSymbols)
    let model = refinementModel.trimmingCharacters(in: .whitespacesAndNewlines)
    if model.isEmpty {
      issues.append(.refinementModelEmpty)
    } else {
      settings.refinementModel = model
    }

    applyCost(to: &settings, issues: &issues)
    applyStyles(to: &settings, issues: &issues)
    applyExcludedApps(to: &settings, issues: &issues)

    keepBaseValues(of: issues, in: &settings, base: base)
    return (settings, issues)
  }

  /// 1つの問題がまとまりのほかの値にも関わる項目を、まとまりごと `base` の値に戻す（サイト別の文体は `applyStyles` で扱う）
  private func keepBaseValues(
    of issues: [SettingsIssue], in settings: inout AppSettings, base: AppSettings
  ) {
    let groups = Set(issues.compactMap(\.group))
    // ショートカットどうしは重ならないように決めるため、1つでも問題があれば全部を前の値にする
    // （一部だけを保存すると、前の値のままのショートカットと同じキーになることがある）
    if groups.contains(.shortcuts) {
      settings.recordingShortcut = base.recordingShortcut
      settings.recordingTrigger = base.recordingTrigger
      settings.editModeShortcut = base.editModeShortcut
      settings.translationShortcut = base.translationShortcut
      settings.askShortcut = base.askShortcut
    }
    if groups.contains(.priceTable) {
      settings.priceTable = base.priceTable
    }
    if groups.contains(.appStyles) {
      settings.appStyleOverrides = base.appStyleOverrides
    }
    if groups.contains(.excludedApps) {
      // 除外は外れるほうが困るため、前の一覧に、正しく入力できている行を足す（7章, AC-12）
      let known = Set(base.excludedApps.map { $0.lowercased() })
      settings.excludedApps =
        base.excludedApps + settings.excludedApps.filter { !known.contains($0.lowercased()) }
    }
  }

  /// 最大録音時間（秒）。入力（分）が数でない・範囲外なら `nil`。
  /// 読み込んだときの表示のままなら、読み込んだ値をそのまま使う（端数のある秒を分に丸めた表示で書き換えない）
  private var maxRecordingDurationSeconds: Double? {
    if maxRecordingMinutes == loadedMaxRecordingMinutes,
      AppSettings.maxRecordingDurationRange.contains(loadedMaxRecordingSeconds)
    {
      return loadedMaxRecordingSeconds
    }
    guard let minutes = Self.amount(maxRecordingMinutes),
      Self.maxRecordingMinutesRange.contains(minutes)
    else { return nil }
    return (minutes * 60).doubleValue
  }

  /// Edit Mode のショートカット（AC-14）。録音ショートカットと同じキーは、どちらの操作か決められないため保存しない
  private func applyEditModeShortcut(
    to settings: inout AppSettings, issues: inout [SettingsIssue]
  ) {
    guard let shortcut = editModeShortcut else {
      settings.editModeShortcut = nil
      return
    }
    if ShortcutRecorder.issue(
      for: shortcut, systemShortcuts: [], acceptsFunctionChord: true) != nil
    {
      issues.append(.editModeShortcut)
    } else if shortcut == recordingShortcut {
      issues.append(.editModeShortcutSameAsRecording)
    } else {
      settings.editModeShortcut = shortcut
    }
  }

  /// 翻訳（#441）。ショートカットは録音・Edit Mode と同じキーなら保存しない。トーンは1つ以上選ぶ。
  /// 直前にパネルで選んだ訳す先（`lastTarget`）は画面にないため、保存済みの値を残す
  private func applyTranslation(to settings: inout AppSettings, issues: inout [SettingsIssue]) {
    settings.translationEnabled = translationEnabled
    if let shortcut = translationShortcut {
      if ShortcutRecorder.issue(
        for: shortcut, systemShortcuts: [], acceptsFunctionChord: true) != nil
      {
        issues.append(.translationShortcut)
      } else if shortcut == recordingShortcut || shortcut == editModeShortcut {
        issues.append(.translationShortcutConflict)
      } else {
        settings.translationShortcut = shortcut
      }
    } else {
      settings.translationShortcut = nil
    }
    var preferences = settings.translationPreferences
    preferences.defaultTarget = translationDefaultTarget
    preferences.targetForJapanese = translationTargetForJapanese
    preferences.usesAppStyle = translationUsesAppStyle
    preferences.closesAfterReplace = translationClosesAfterReplace
    preferences.showsKeyPhrases = translationShowsKeyPhrases
    preferences.historyEnabled = translationHistoryEnabled
    preferences.historyRetention = translationHistoryRetention
    preferences.modelTier = translationModelTier
    preferences.accurateModel = translationAccurateModel
    preferences.style = translationStyle
    preferences.reading = translationReading
    preferences.sendsOnEnter = translationSendsOnEnter
    settings.translationPreferences = preferences
  }

  /// 気軽に聞く（#446）。ショートカットは録音・Edit Mode・翻訳と同じキーなら保存しない。
  /// モデル名は空なら整形用モデル名を使う（`AskPreferences` が前後の空白を除き、空なら `nil` にする）
  private func applyAsk(to settings: inout AppSettings, issues: inout [SettingsIssue]) {
    settings.askEnabled = askEnabled
    if let shortcut = askShortcut {
      if ShortcutRecorder.issue(
        for: shortcut, systemShortcuts: [], acceptsFunctionChord: true) != nil
      {
        issues.append(.askShortcut)
      } else if shortcut == recordingShortcut || shortcut == editModeShortcut
        || shortcut == translationShortcut
      {
        issues.append(.askShortcutConflict)
      } else {
        settings.askShortcut = shortcut
      }
    } else {
      settings.askShortcut = nil
    }
    settings.askPreferences = AskPreferences(model: askModel, usesAppStyle: askUsesAppStyle)
    settings.askHistoryEnabled = askHistoryEnabled
    settings.askHistoryRetention = askHistoryRetention
  }

  private func applyCost(to settings: inout AppSettings, issues: inout [SettingsIssue]) {
    let rows = priceRows.filter { !$0.isBlank }
    // 単価表は各社の公開価格に合わせてドル、予算は円で持つ（AI-05 の macOS の例外）
    let currency = CloudCostBridge.dollarCode

    if budgetLimit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      // 空欄なら上限なし（AI-04）。以前の円以外の予算は、画面のボタンで消すまで残す（知らないうちに上限なしにしない）
      if legacyBudget == nil { settings.monthlyBudget = nil }
    } else if let limit = Self.amount(budgetLimit) {
      settings.monthlyBudget = MonthlyBudgetSetting(
        limitAmount: limit, currencyCode: CloudCostBridge.yenCode)
    } else {
      issues.append(.budgetLimit)
    }

    if !rows.isEmpty, priceUpdatedOn == nil {
      issues.append(.priceUpdatedOnMissing)
    }
    var prices: [ModelPriceSetting] = []
    var seenModels: Set<String> = []
    for row in rows {
      let model = row.model.trimmingCharacters(in: .whitespacesAndNewlines)
      if model.isEmpty {
        issues.append(.priceModelEmpty(rowID: row.id))
      } else if !seenModels.insert(model).inserted {
        issues.append(.priceModelDuplicate(rowID: row.id))
      }
      guard let input = Self.amount(row.inputPerMillionTokens),
        let output = Self.amount(row.outputPerMillionTokens)
      else {
        issues.append(.priceAmount(rowID: row.id))
        continue
      }
      if let price = ModelPriceSetting(
        model: model, inputPerMillionTokens: input, outputPerMillionTokens: output)
      {
        prices.append(price)
      }
    }
    settings.priceTable = PriceTableSetting(
      currencyCode: currency, updatedOn: priceUpdatedOn, prices: prices)
  }

  private func applyStyles(to settings: inout AppSettings, issues: inout [SettingsIssue]) {
    var appOverrides: [String: RefinementStyle] = [:]
    for row in appStyleRows where !row.isBlank {
      let bundleID = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
      guard Self.isPlausibleBundleID(bundleID) else {
        issues.append(.appBundleID(rowID: row.id))
        continue
      }
      // 大文字・小文字の違いは同じアプリとみなす（`AppStyleResolver` と同じ）
      guard appOverrides.updateValue(row.style, forKey: bundleID.lowercased()) == nil else {
        issues.append(.appBundleIDDuplicate(rowID: row.id))
        continue
      }
    }
    settings.appStyleOverrides = appOverrides

    var siteOverrides: [String: RefinementStyle] = [:]
    for row in siteStyleRows where !row.isBlank {
      // 保存時（`AppSettings`）にも `SiteHost(host:)` で正規化されるため、同じ正規化を通した値で重複を判定する
      // （`www.www.example.com` のように、正規化を重ねると変わる値で行が黙って消えないように）
      guard let input = SiteHost(userInput: row.key), let host = SiteHost(host: input.rawValue)
      else {
        issues.append(.siteHost(rowID: row.id))
        continue
      }
      // `www.` の有無・スキーム・パスの違いは同じサイトとみなす（`SiteHost` の正規化）
      guard siteOverrides.updateValue(row.style, forKey: host.rawValue) == nil else {
        issues.append(.siteHostDuplicate(rowID: row.id))
        continue
      }
    }
    settings.siteIdentificationAllowed = siteIdentificationAllowed
    // 問題があるときは代入しない。`base` の値を代入し直すと、正規化がもう一度かかって変わることがある
    if !issues.contains(where: { $0.group == .siteStyles }) {
      settings.siteStyleOverrides = siteOverrides
    }
  }

  private func applyExcludedApps(to settings: inout AppSettings, issues: inout [SettingsIssue]) {
    var apps: [String] = []
    var seen: Set<String> = []
    for row in excludedAppRows where !row.isBlank {
      let bundleID = row.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
      guard Self.isPlausibleBundleID(bundleID) else {
        issues.append(.excludedAppBundleID(rowID: row.id))
        continue
      }
      // 大文字・小文字の違いは同じアプリとみなす（`SensitiveInputPolicy` と同じ）
      guard seen.insert(bundleID.lowercased()).inserted else {
        issues.append(.excludedAppDuplicate(rowID: row.id))
        continue
      }
      apps.append(bundleID)
    }
    settings.excludedApps = apps
  }

  // MARK: - 文字列と値の変換

  private static let posix = Locale(identifier: "en_US_POSIX")

  /// 半角数字と小数点（`.`）だけの 0 以上の数。桁区切り・符号・指数表記・全角数字は受け付けない
  static func amount(_ text: String) -> Decimal? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil else { return nil }
    return Decimal(string: trimmed, locale: posix)
  }

  /// 地域設定によらず、小数点を `.` にした文字列
  static func text(amount: Decimal) -> String {
    NSDecimalNumber(decimal: amount).description(withLocale: posix)
  }

  /// 最大録音時間として入力できる範囲（分, REC-05）。`AppSettings.maxRecordingDurationRange`（1〜3600 秒）の中に収める
  static let maxRecordingMinutesRange: ClosedRange<Decimal> = 1...60

  /// 秒を分にした文字列。小数第2位までに丸める（例: 300 秒 → "5"、90 秒 → "1.5"）
  static func text(minutesOf seconds: Double) -> String {
    // 保存値は 1〜3600 秒に収めてあるため、100 分の 1 分の整数にしても桁あふれしない
    let hundredths = Int((seconds / 60 * 100).rounded())
    return text(amount: Decimal(hundredths) / 100)
  }

  /// bundle ID として入力ミスでないか。ASCII の英数字・`.`・`-`・`_` だけからなる
  static func isPlausibleBundleID(_ text: String) -> Bool {
    !text.isEmpty
      && text.unicodeScalars.allSatisfy { scalar in
        scalar.isASCII
          && (CharacterSet.alphanumerics.contains(scalar) || ".-_".unicodeScalars.contains(scalar))
      }
  }

  /// 日付選択の値を、その暦での年月日にする
  static func calendarDay(of date: Date, in calendar: Calendar) -> CalendarDay? {
    let components = calendar.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year, let month = components.month, let day = components.day
    else { return nil }
    return CalendarDay(year: year, month: month, day: day)
  }

  /// 年月日を、その暦での日付選択の値にする
  static func date(of day: CalendarDay, in calendar: Calendar) -> Date? {
    calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
  }
}

extension Decimal {
  fileprivate var doubleValue: Double {
    NSDecimalNumber(decimal: self).doubleValue
  }
}

/// 設定を保存できない理由。利用者の入力値（bundle ID・サイト・モデル名など）は含めず、項目と行の識別子だけを持つ
struct SettingsValidationError: Error, Hashable, Sendable {
  let issues: [SettingsIssue]
}

/// 入力の問題（項目ごと）
enum SettingsIssue: Hashable, Sendable {
  /// 録音ショートカットが登録できない組み合わせ（修飾キー単独・Fn を含む等, REC-01）
  case recordingShortcut
  /// Edit Mode のショートカットが登録できない組み合わせ（AC-14）
  case editModeShortcut
  /// Edit Mode のショートカットが録音ショートカットと同じ（AC-14）
  case editModeShortcutSameAsRecording
  /// 翻訳のショートカットが登録できない組み合わせ（TRN-01）
  case translationShortcut
  /// 翻訳のショートカットが録音・Edit Mode のショートカットと同じ（TRN-01）
  case translationShortcutConflict
  /// 気軽に聞くのショートカットが登録できない組み合わせ（ASK-01）
  case askShortcut
  /// 気軽に聞くのショートカットが録音・Edit Mode・翻訳のショートカットと同じ（ASK-01）
  case askShortcutConflict
  /// 残っている質問の履歴を消している途中に、履歴をオンにした（ASK-08）
  case askHistoryRemoving
  /// 最大録音時間（分）が数でない、または範囲外（REC-05）
  case maxRecordingDuration
  /// 整形用モデル名が空（AI-07）
  case refinementModelEmpty
  /// 月次予算の上限が数でない（AI-04, AI-05）
  case budgetLimit
  /// 単価があるのに更新日がない（AI-05）
  case priceUpdatedOnMissing
  case priceModelEmpty(rowID: Int)
  case priceModelDuplicate(rowID: Int)
  /// 単価が数でない
  case priceAmount(rowID: Int)
  case appBundleID(rowID: Int)
  case appBundleIDDuplicate(rowID: Int)
  /// ホスト名・URL として読めない（CTX-02）
  case siteHost(rowID: Int)
  case siteHostDuplicate(rowID: Int)
  /// 除外アプリの bundle ID の形でない（7章, AC-12）
  case excludedAppBundleID(rowID: Int)
  case excludedAppDuplicate(rowID: Int)

  /// 行に属する問題なら、その行の識別子
  var rowID: Int? {
    switch self {
    case .priceModelEmpty(let id), .priceModelDuplicate(let id), .priceAmount(let id),
      .appBundleID(let id), .appBundleIDDuplicate(let id), .siteHost(let id),
      .siteHostDuplicate(let id), .excludedAppBundleID(let id), .excludedAppDuplicate(let id):
      id
    default:
      nil
    }
  }

  /// 1つでも問題があれば、まとめて前の値のままにする項目のまとまり
  enum Group {
    case shortcuts, priceTable, appStyles, siteStyles, excludedApps
  }

  /// 問題がまとまりのほかの値にも関わるときの、そのまとまり
  var group: Group? {
    switch self {
    case .recordingShortcut, .editModeShortcut, .editModeShortcutSameAsRecording,
      .translationShortcut, .translationShortcutConflict, .askShortcut, .askShortcutConflict:
      .shortcuts
    case .priceUpdatedOnMissing, .priceModelEmpty, .priceModelDuplicate, .priceAmount: .priceTable
    case .appBundleID, .appBundleIDDuplicate: .appStyles
    case .siteHost, .siteHostDuplicate: .siteStyles
    case .excludedAppBundleID, .excludedAppDuplicate: .excludedApps
    default: nil
    }
  }

  /// 画面に出す文言。利用者の入力値は埋め込まない
  var message: String {
    switch self {
    case .recordingShortcut:
      return "このショートカットは割り当てられません。記録し直すか、解除してください。"
    case .editModeShortcut:
      return "このショートカットは Edit Mode に割り当てられません。記録し直すか、解除してください。"
    case .translationShortcut:
      return "このショートカットは翻訳に割り当てられません。記録し直すか、解除してください。"
    case .translationShortcutConflict:
      return "翻訳のショートカットは、録音・Edit Mode のショートカットとは別のキーにしてください。"
    case .askShortcut:
      return "このショートカットは気軽に聞くに割り当てられません。記録し直すか、解除してください。"
    case .askShortcutConflict:
      return "気軽に聞くのショートカットは、録音・Edit Mode・翻訳のショートカットとは別のキーにしてください。"
    case .askHistoryRemoving:
      return "残っている質問の履歴を消している途中です。消し終えてから、もう一度オンにして保存してください。"
    case .editModeShortcutSameAsRecording:
      return "Edit Mode のショートカットは、録音のショートカットとは別のキーにしてください。"
    case .maxRecordingDuration:
      return "最大録音時間は 1〜60 分の数を半角で入力してください（例: 5、1.5）。"
    case .refinementModelEmpty:
      return "整形用モデル名を入力してください。"
    case .budgetLimit:
      return "月次予算は 0 以上の円の金額を半角で入力してください（桁区切りなし）。上限を設けないときは空欄にします。"
    case .priceUpdatedOnMissing:
      return "単価表の更新日を入力してください。"
    case .priceModelEmpty:
      return "モデル名を入力してください。"
    case .priceModelDuplicate:
      return "同じモデルの単価がほかの行にあります。"
    case .priceAmount:
      return "単価は 0 以上の数を半角で入力してください（桁区切りなし）。"
    case .appBundleID:
      return "bundle ID は英数字・ピリオド・ハイフン・アンダースコアで入力してください（例: com.apple.mail）。"
    case .appBundleIDDuplicate:
      return "同じアプリの上書きがほかの行にあります。"
    case .siteHost:
      return "サイトはホスト名か URL で入力してください（例: mail.example.com）。"
    case .siteHostDuplicate:
      return "同じサイトの上書きがほかの行にあります（www. の有無は同じサイトとみなします）。"
    case .excludedAppBundleID:
      return "bundle ID は英数字・ピリオド・ハイフン・アンダースコアで入力してください（例: com.example.app）。"
    case .excludedAppDuplicate:
      return "同じアプリがほかの行にあります（大文字・小文字の違いは同じアプリとみなします）。"
    }
  }
}

/// 保存はできるが利用者に知らせる事柄
enum SettingsNotice: Hashable, Sendable {
  /// 高速モードを選んでいるが、モデル保持を許可していない（6章）。バランスモードとして扱う
  case performanceRetentionNotAllowed
  /// クラウド AI を選んでいて、月次予算が未設定（AI-04）。上限なしで送る
  case budgetNotSet
  /// 以前に円以外で保存した月次予算がある。円の金額を入れるか、消すまで使い続ける
  case legacyBudget(limit: Decimal, currencyCode: String)
  /// 月次予算はあるが、単価表に選んだ送信先（Claude・OpenAI API キー方式）の整形用モデルがない（AI-05）。費用を推定できない
  case refinementModelNotInPriceTable
  /// 翻訳の AI モデルで「高精度」を選び、月次予算もあるが、単価表に高精度のモデルがない（AI-05, TRN-16）。翻訳を送らない
  case translationAccurateModelNotInPriceTable
  /// Sign in with ChatGPT を選んでいるが、整形用モデルを選んでいない（#50）。選ぶまで送らない
  case chatGPTModelNotSelected
  /// OpenAI API キー方式を選んでいるが、整形用モデル名を入力していない（#58）。入力するまで送らない
  case openAIModelNotEntered

  /// 費用のタブに出す案内か
  var isCostNotice: Bool {
    switch self {
    case .budgetNotSet, .legacyBudget, .refinementModelNotInPriceTable: true
    case .performanceRetentionNotAllowed, .chatGPTModelNotSelected, .openAIModelNotEntered,
      .translationAccurateModelNotInPriceTable:
      false
    }
  }

  var message: String {
    switch self {
    case .performanceRetentionNotAllowed:
      "高速モードでのモデル保持を許可していないため、バランスモードとして扱います。"
    case .budgetNotSet:
      "月次予算が空欄のため、クラウド AI へは上限なしで送ります。上限を設けるには、円で金額を入れてください。"
    case .legacyBudget(let limit, let code):
      "以前に \(limit.formatted(.currency(code: code))) で設定した月次予算が、今も上限の判定に使われています。円の欄に金額を入れると置き換わります。"
    case .refinementModelNotInPriceTable:
      "単価表に整形用モデルがないため、費用を推定できません。予算の判定では、推定できない送信は行いません。"
    case .translationAccurateModelNotInPriceTable:
      "単価表に翻訳の高精度のモデルがないため、費用を推定できません。予算を設定している間は、高精度では翻訳を送りません。"
    case .chatGPTModelNotSelected:
      "ChatGPT の整形用モデルが選ばれていません。サインインしてからモデルを選ぶまで、ChatGPT へは送らず Local Basic で整形します。"
    case .openAIModelNotEntered:
      "OpenAI API キー方式の整形用モデル名が入力されていません。入力するまで、ChatGPT（OpenAI）へは送らず Local Basic で整形します。"
    }
  }
}

// MARK: - 文字を入れるタイミング（2.2節）

extension SettingsForm {
  /// 「話した言葉を表示する」（AC-03）。停止後にまとめて入れる2つの入力モード（Instant・Realtime Preview）を切り替える。
  /// 話しながら入れる（Realtime Direct）の間は使わないため、変えても入力モードを変えない
  var showsSpokenWords: Bool {
    get { inputMode == .realtimePreview }
    set {
      guard !insertsWhileSpeaking else { return }
      inputMode = newValue ? .realtimePreview : .instant
    }
  }

  /// 「話しながら入れる」（AC-15。実験中）。オフに戻すと、変える前の「話した言葉を表示する」に戻す
  var insertsWhileSpeaking: Bool {
    get { inputMode == .realtimeDirect }
    set {
      guard newValue != insertsWhileSpeaking else { return }
      if newValue {
        spokenWordsBeforeDirect.isOn = showsSpokenWords
        inputMode = .realtimeDirect
      } else {
        inputMode = spokenWordsBeforeDirect.isOn ? .realtimePreview : .instant
      }
    }
  }

  /// 保存した値で作り直す。画面を開いている間だけ覚える選択は、保存では忘れない
  mutating func reloadAfterSaving(_ settings: AppSettings) {
    let remembered = spokenWordsBeforeDirect
    self = SettingsForm(settings: settings)
    spokenWordsBeforeDirect = remembered
  }
}

/// 画面を開いている間だけ覚える選択。保存しない値なので、未保存の変更の判定（`SettingsForm` の比較）には含めない
private struct RememberedChoice: Hashable {
  var isOn = false

  static func == (lhs: Self, rhs: Self) -> Bool { true }
  func hash(into hasher: inout Hasher) {}
}
