import Foundation
import UtterCore

/// アプリケーション設定（2.1節, 2.2節, 2.3節, 5章, 6章, 7章）。保存は `AppSettingsStore` が行う。
///
/// 壊れた値・型が合わない値は項目ごとに既定値へ戻し、未知の版はすべて既定値で復元する。
/// 同意状態は、読めなければ「すべて未同意」に倒す（AC-06）。
/// API キー・トークンを入れる項目は持たない（Keychain の責務）。項目を足すときも秘密情報を入れない。
public struct AppSettings: Hashable, Sendable {
  /// 現在の設定の版番号。保存形式を変えたら上げ、`init(from:)` の移行の入口に旧版からの読み替えを足す。
  ///
  /// - 版 1：#119 時点の形式。それ以前の #76 の形式も版 1 を名乗るが、アプリが未リリースで利用者データが
  ///   ないため移行しない（読める項目だけ復元し、ほかは既定値になる）
  /// - 版 2：録音の操作方式・録音ショートカット・入力モード・整形モード・モデル保持モード、
  ///   サイト単位の識別の許可とサイト別のスタイル上書き（CTX-02）を追加。
  ///   版 1 の項目はそのまま引き継ぎ（旧既定の整形用モデル名だけ新しい既定値に置き換える）、追加した項目は既定値で補う。
  ///   サイト別の項目は版 2 のリリース前に足した。ない保存値は既定値（許可なし・上書きなし）で読むため、版を分けない。
  ///   Edit Mode のショートカット（AC-14）も版 2 に足した。ない保存値は未割り当てで読み、既存の項目は変えないため版を分けない
  ///   （版を上げると、上げる前のアプリが新しい保存値を未知の版としてすべて既定値で読むため）。
  ///   クラウド STT を使うか（#188）も同じ理由で版 2 に足した。ない保存値は無効で読む。
  ///   クラウド整形の送信先（Sign in with ChatGPT, #50）と ChatGPT の整形用モデル名も同じ理由で版 2 に足した。
  ///   ない保存値は Claude・モデル名未選択で読む。
  ///   処理中の押下の動作・Esc でのキャンセル・クラウド間の自動切り替え・一時音声の保持期限（#199）も同じ理由で版 2 に足した。
  ///   ない保存値は、何もしない・キャンセルする・切り替えない・24時間で読む。
  ///   クラウド整形の送信先の OpenAI API キー方式（#58）と、その整形用モデル名も同じ理由で版 2 に足した。
  ///   ない保存値はモデル名未選択で読む。足す前のアプリへ戻すと、知らない送信先を Claude として読むため、
  ///   Claude への同意・API キー・予算がそろっていれば Claude へ送る。足す前のアプリで設定を保存すると、送信先は
  ///   Claude で上書きされ、`openAIRefinementModel`（知らない項目）は消える（docs/既知の制限.md）。
  ///   記号の名前を記号にする変換のオン・オフとオフにした記号（TXT-05, #289）も同じ理由で版 2 に足した。
  ///   ない保存値は、全体はオン・オフにした記号はなしで読む。
  ///   HUD の見た目（#311）も同じ理由で版 2 に足した。ない・知らない保存値はコンパクトで読む。
  ///   無効にしたアプリ別スタイルの区分（#315）も同じ理由で版 2 に足した。ない保存値は空（すべて有効）で読む。
  ///   使用量と費用の統計を記録するか（AI-08, #296）も同じ理由で版 2 に足した。ない保存値はオン（記録する）で読む。
  ///   入力履歴の保存期間（iOS-HIST-03, #293）も同じ理由で版 2 に足した。ない・知らない保存値は30日で読む。
  ///   録音の入力感度（REC-07）も同じ理由で版 2 に足した。ない・知らない保存値は標準（1倍）で読む
  public static let currentVersion = 2

  /// 最大録音時間の既定値（秒）。REC-05（暫定5分）
  public static let defaultMaxRecordingDuration = Double(
    SessionConfiguration.defaultMaxRecordingDuration.components.seconds)

  /// 最大録音時間として受け付ける範囲（秒）。REC-05。`Duration` へ変換して `SessionConfiguration` に渡せる範囲に限る
  /// （極端に大きい値は変換時に停止し、極端に小さい値は 0 に丸められて拒否されるため）。上限 1 時間は暫定
  public static let maxRecordingDurationRange: ClosedRange<Double> = 1...3600

  /// 異常終了で残った一時音声の保持期限の既定値（時間）。7章（暫定24時間）
  public static let defaultTemporaryAudioRetentionHours = 24

  /// 一時音声の保持期限として受け付ける範囲（時間）。7章, AC-10。上限 7 日は暫定
  public static let temporaryAudioRetentionHoursRange: ClosedRange<Int> = 1...168

  /// 整形用モデル名の既定値（AI-07: 低遅延の小型モデル）。Claude Haiku 5.5。
  /// 廃止・改名されたら既定値をここで直し、旧既定値のまま保存された設定は版の移行で新しい既定値に置き換える
  public static let defaultRefinementModel = "claude-haiku-5-5"

  /// ペットの識別子の既定値（PET-02, #317）。組み込みの「ねこ」（#318）
  public static let defaultPetID = "cat"

  /// 版 1 の整形用モデル名の既定値。提供終了しており、AI-07（低遅延の小型モデル）にも合わない。
  /// 版 1 は利用者が選ばなくても既定値を保存するため、この値は既定値のまま保存されたものとみなして移行する
  static let version1DefaultRefinementModel = "claude-3-5-sonnet-20241022"

  /// 設定の版番号。常に `currentVersion`
  public var version: Int { Self.currentVersion }

  /// 最大録音時間（秒）。REC-05。`maxRecordingDurationRange` の外・非有限の値は既定値に戻す
  public var maxRecordingDuration: Double {
    didSet { maxRecordingDuration = Self.normalizedMaxRecordingDuration(maxRecordingDuration) }
  }

  /// 録音の操作方式（Toggle / Push-to-talk）。REC-01, REC-02。既定は Toggle（1章: 初期録音操作は Toggle）
  public var recordingTrigger: ShortcutTriggerMode

  /// 録音ショートカット（REC-01, REC-02）。既定は未設定（`nil`）。
  ///
  /// 保存時は割り当てられるかを判定しない。修飾キー単独を使えるか・競合・Esc の予約は、
  /// 利用時に `ShortcutValidator`（`ShortcutCapabilities`）で判定する
  public var recordingShortcut: KeyCombination?

  /// 認識中・整形中に録音ショートカットをもう一度押したときの動作（REC-06）。既定は何もしない
  public var recordingPressWhileProcessing: ShortcutPressWhileProcessing

  /// セッション中の Esc でキャンセルするか（REC-01）。既定はする。
  /// Esc の捕捉そのものは capability（`ShortcutCapabilities`）でも決め、無効ならこの設定でオンにしても使わない
  public var escapeCancelEnabled: Bool

  /// Edit Mode（AC-14）を始めるショートカット。録音ショートカットとは別のキーにする。既定は未割り当て（`nil`）で、
  /// 割り当てるまで Edit Mode を使わない。
  ///
  /// 録音ショートカットと同じキーかは保存時（設定画面）と登録時に判定し、同じなら登録しない
  public var editModeShortcut: KeyCombination?

  /// 翻訳（TRN-01, #438）を使うか。既定はオフで、オフの間はショートカットもメニューの項目も出さない
  public var translationEnabled: Bool

  /// 翻訳を始めるショートカット（#438）。既定は未割り当て（`nil`）。録音・Edit Mode と同じキーなら登録しない
  public var translationShortcut: KeyCombination?

  /// 翻訳の訳す先・表示するトーンなど（#441）
  public var translationPreferences = TranslationPreferences()

  /// 気軽に聞くのモデル・スタイル区分・選択テキストを自動で添えるか（#446）
  public var askPreferences = AskPreferences()

  /// 気軽に聞く（ASK-01, #438）を使うか。既定はオフで、オフの間はショートカットもメニューの項目も出さない
  public var askEnabled: Bool

  /// 気軽に聞くを始めるショートカット（#438）。既定は未割り当て（`nil`）。録音・Edit Mode・翻訳と同じキーなら登録しない
  public var askShortcut: KeyCombination?

  /// 入力モード（2.2節）。既定は Instant（MVP 標準）
  public var inputMode: InputMode

  /// 録音の入力感度（REC-07）。既定は標準（1倍。サンプルを変えない）。macOS だけが使い、録音を始める時点の値を使う
  public var inputSensitivity: InputSensitivity

  /// 録音のセッションの音声認識にクラウド STT を使うか（4章, #188, MVP 外）。既定は無効（ローカルのエンジン）。
  ///
  /// 有効にしても、音声送信の同意（`.transmission(.speechRecognition)`）・API キー・予算がそろわなければ送らない（AC-06）
  public var cloudSpeechRecognitionEnabled: Bool

  /// 整形モード（Raw / Natural / Structured, TXT-01）。既定は Natural
  public var refinementMode: RefinementModeSetting

  /// 整形の処理系（Local Basic / クラウド AI）。AI-03
  public var refinementEngine: RefinementEngine

  /// クラウド AI を選んだときの送信先（AI-01, #50, #58）。既定は Claude。
  /// Sign in with ChatGPT と OpenAI API キー方式は macOS だけが使う。iOS はこの項目を読まず Claude を使う。
  /// 選んでも、同意・サインイン（または API キー・予算）がそろわなければ送らない（AC-06）
  public var cloudRefinementProvider: CloudRefinementProvider

  /// Sign in with ChatGPT の整形用モデル名（AI-07, S4）。サインインしたアカウントのモデル一覧から選ぶ。
  /// 既定は空（未選択）で、空の間は送らない。モデル名をコードに固定しない
  public var chatGPTRefinementModel: String {
    didSet { chatGPTRefinementModel = Self.trimmed(chatGPTRefinementModel) }
  }

  /// OpenAI API キー方式の整形用モデル名（AI-07, #58）。利用者が入力する。
  /// 既定は空（未選択）で、空の間は送らない。モデル名をコードに固定しない
  public var openAIRefinementModel: String {
    didSet { openAIRefinementModel = Self.trimmed(openAIRefinementModel) }
  }

  /// クラウド整形が失敗したとき、もう一方のクラウド（Claude / Sign in with ChatGPT）で整形し直すか（AI-04, macOS のみ）。
  /// 既定は無効。有効にしても、切り替え先への送信の同意と、その送信先の条件（API キー・予算、またはサインイン・モデル名）が
  /// そろわなければ送らない（AC-06）。OpenAI API キー方式へは切り替えない（AI-01）
  public var cloudRefinementFallbackEnabled: Bool

  /// アプリ別のスタイル上書き（CTX-02）。キーは小文字に正規化した bundle ID（`AppStyleResolver` と同じ）
  public var appStyleOverrides: [String: RefinementStyle] {
    didSet { appStyleOverrides = Self.normalizedOverrides(appStyleOverrides) }
  }

  /// Web サイト単位の識別を許可しているか（CTX-02）。既定は無効（明示的許可制）。
  /// 許可を外してもサイト別の上書きは消さない（`SiteStyleResolver` と同じ）
  public var siteIdentificationAllowed: Bool

  /// サイト別のスタイル上書き（CTX-02）。キーは `SiteHost(host:)` で正規化したホスト名で、正規化できないキーは除く。
  /// ホスト名は閲覧先を表すため、ログに出さない・クラウドへ送らない（CTX-03）
  public var siteStyleOverrides: [String: RefinementStyle] {
    didSet { siteStyleOverrides = Self.normalizedSiteOverrides(siteStyleOverrides) }
  }

  /// 整形用 AI モデル名（AI-07）。前後の空白を除いて持ち、空になれば既定値に戻す
  public var refinementModel: String {
    didSet { refinementModel = Self.normalizedModel(refinementModel) }
  }

  /// 単価表と更新日（AI-05）。既定は空（費用を推定できない）
  public var priceTable: PriceTableSetting

  /// 月次予算（AI-04, AI-05）。未設定なら `nil`
  public var monthlyBudget: MonthlyBudgetSetting?

  /// クラウド送信の同意状態（AC-06, AI-04）。既定はすべて未同意
  public var consentState: ConsentState

  /// 履歴の記録を有効にするか（既定: 無効, 7章）。無効にすると「キーボードに履歴を出す」も一緒に無効にする
  public var historyEnabled: Bool {
    didSet {
      if !historyEnabled { keyboardHistoryEnabled = false }
    }
  }

  /// iOS のキーボードに最近の履歴（整形後の文の最新 20 件）を出すか（既定: 出さない, iOS-HIST-04）。
  /// 履歴が有効なときだけ有効にできる（履歴が無効なら代入しても無効のまま）
  public var keyboardHistoryEnabled: Bool {
    get { historyEnabled && keyboardHistoryRequested }
    set { keyboardHistoryRequested = historyEnabled && newValue }
  }

  /// 整形のカスタム指示（書式・トーン・句読点の好み, #298）。空なら使わない。iOS のスタイルの画面で書き、Claude への整形に添える
  public var customInstruction: String

  /// 推定費用を円でも並べて出すか（#298）。表示のための換算で、予算の判定と記録は元の通貨のまま（AI-04・AI-05 の表示の例外）
  public var yenDisplayEnabled: Bool

  /// 1 ドルあたりの円。未設定なら `nil`。
  /// iOS は円での表示（#298）に使い、利用者が入力する（自動では取りに行かない）。
  /// macOS は円で入れた月次予算をドルに直す判定（AI-05 の macOS の例外）に使い、公開の為替レートを自動で取って入れる
  public var yenPerDollar: Decimal?

  /// `yenPerDollar` を自動で取ったときの、レートの公表日（macOS）。利用者が入力したレートや未設定なら `nil`
  public var yenPerDollarPublishedOn: CalendarDay?

  /// 「キーボードに履歴を出す」の保存値。読むときは `keyboardHistoryEnabled`（履歴が有効なときだけ有効）を使う
  private var keyboardHistoryRequested: Bool

  /// 入力履歴の保存期間（iOS-HIST-03）。既定は30日。過ぎた履歴は iOS の本体アプリが自動で消す（macOS は `macHistoryRetention` を使う）
  public var historyRetention: InputHistoryRetention

  /// macOS の入力履歴の保存期間（7章）。既定は無期限で、利用者が期間を選んだときだけ、過ぎた履歴を消す。
  /// macOS は期間を扱う前から `historyRetention` を既定の30日のまま保存していたため、それを読むと選んでいない期限で消してしまう。
  /// そのため別の項目で持つ
  public var macHistoryRetention: InputHistoryRetention

  /// 「気軽に聞く」の質問の履歴を残すか（既定: 残さない, ASK-08）。端末の中だけに保存し、同期しない
  public var askHistoryEnabled: Bool

  /// 質問の履歴の保持期間（ASK-08）。既定は7日。過ぎた履歴は起動時と保存の前に消す
  public var askHistoryRetention: AskHistoryRetention

  /// 使用量と費用の統計を記録するか（AI-08）。既定は記録する。本文を含まない数だけを端末の中に残し、外部へは送らない。
  /// オフの間は新しく記録しない（残っている統計は「統計を消す」で消す）
  public var usageStatisticsEnabled: Bool

  /// STT モデルの保持モード（6章）。既定はバランスモード（標準）
  public var modelRetentionMode: ModelRetentionModeSetting

  /// 高速モードでのモデル保持を利用者が許可したか（6章）。既定は未許可。
  /// 許可がなければ、高速モードを選んでいてもバランスモードとして扱う（UtterSpeech の `ModelRetentionPolicy`）
  public var performanceRetentionAllowed: Bool

  /// 異常終了で残った一時音声の保持期限（時間）。7章, AC-10。`temporaryAudioRetentionHoursRange` の外の値は既定値に戻す
  public var temporaryAudioRetentionHours: Int {
    didSet {
      temporaryAudioRetentionHours = Self.normalizedRetentionHours(temporaryAudioRetentionHours)
    }
  }

  /// 無効にした既定の対応表の区分（CTX-01, #315）。UtterCore の `AppStyleGroup` の rawValue で持つ。
  ///
  /// 知らない識別子も消さずに残し、判定に使うときに無視する。重複と空の値は除き、並びはそろえる
  public var disabledStyleGroups: [String] {
    didSet { disabledStyleGroups = Self.normalizedIdentifiers(disabledStyleGroups) }
  }

  /// HUD の見た目（REC-03, #311）。既定はコンパクト
  public var hudStyle: HUDStyle

  /// 録音中・認識中・整形中の HUD を出す場所（REC-03）。既定は下（Dock の上）。挿入中から後の表示は、これによらず上に出す
  public var hudPlacement: HUDPlacement

  /// HUD の大きさ（REC-03）。既定は小さめ
  public var hudSize: HUDSize

  /// 録音の開始・停止・キャンセルで効果音を鳴らすか（REC-03）。macOS だけが使う。既定はオン
  public var sessionSoundsEnabled: Bool

  /// ペットを出すか（PET-01, #317）。任意機能のため既定はオフ
  public var petEnabled: Bool

  /// 選んだペットの識別子（PET-02, #317）。組み込みのペットの名前（既定は `cat`）か、自作のペット（#323）の識別子。
  ///
  /// 知らない識別子も消さずに残し、描画するときに組み込みの既定へ戻す。前後の空白は除き、空なら既定にする
  public var petID: String {
    didSet { petID = Self.normalizedPetID(petID) }
  }

  /// ペットの大きさ（PET-03, #317）。既定は中
  public var petSize: PetSize

  /// ペットを置く場所（PET-03, #317）。既定は HUD の横
  public var petPlacement: PetPlacement

  /// ペットを録音から入力完了までの間だけ出すか（#317, #321）。既定はオフ（有効にしている間は待機中も出す）
  public var petOnlyWhileActive: Bool

  /// 画面の隅のペットを動かした位置（#331）。`nil`（既定）なら主画面の右下に出す。有限でない値は持たない
  public var petPosition: PetPosition? {
    didSet { petPosition = Self.normalizedPetPosition(petPosition) }
  }

  /// 話した記号の名前を記号にする変換（TXT-05）を使うか。既定は使う。Raw では設定によらず変えない
  public var spokenSymbolConversionEnabled: Bool

  /// 記号の名前を記号にする変換でオフにした記号（TXT-05）。UtterText の `SpokenSymbol` の rawValue で持つ。
  ///
  /// 表の版が上がってもオフのままにするため、記号の名前（rawValue）で保存し、表から消えた記号の値も消さずに残す
  /// （変換に使うときに `SpokenSymbolSettings` が知らない値を無視する）。重複と空の値は除き、並びはそろえる
  public var disabledSpokenSymbols: [String] {
    didSet { disabledSpokenSymbols = Self.normalizedIdentifiers(disabledSpokenSymbols) }
  }

  /// 利用者が指定した除外アプリ（7章, AC-12）。`SensitiveInputPolicy(excludedApps:)` に渡す。
  /// 表示のため入力した値をそのまま持ち、空白だけの値と重複は除く
  public var excludedApps: [String] {
    didSet { excludedApps = Self.normalizedExcludedApps(excludedApps) }
  }

  /// 既定値を使う設定を作成する
  public init(
    maxRecordingDuration: Double = AppSettings.defaultMaxRecordingDuration,
    recordingTrigger: ShortcutTriggerMode = .toggle,
    recordingShortcut: KeyCombination? = nil,
    recordingPressWhileProcessing: ShortcutPressWhileProcessing = .ignore,
    escapeCancelEnabled: Bool = true,
    editModeShortcut: KeyCombination? = nil,
    translationEnabled: Bool = false,
    translationShortcut: KeyCombination? = nil,
    askEnabled: Bool = false,
    askShortcut: KeyCombination? = nil,
    inputMode: InputMode = .instant,
    inputSensitivity: InputSensitivity = .standard,
    cloudSpeechRecognitionEnabled: Bool = false,
    refinementMode: RefinementModeSetting = .natural,
    refinementEngine: RefinementEngine = .localBasic,
    cloudRefinementProvider: CloudRefinementProvider = .claude,
    chatGPTRefinementModel: String = "",
    openAIRefinementModel: String = "",
    cloudRefinementFallbackEnabled: Bool = false,
    appStyleOverrides: [String: RefinementStyle] = [:],
    siteIdentificationAllowed: Bool = false,
    siteStyleOverrides: [String: RefinementStyle] = [:],
    refinementModel: String = AppSettings.defaultRefinementModel,
    priceTable: PriceTableSetting = .empty,
    monthlyBudget: MonthlyBudgetSetting? = nil,
    consentState: ConsentState = ConsentState(),
    historyEnabled: Bool = false,
    historyRetention: InputHistoryRetention = .default,
    macHistoryRetention: InputHistoryRetention = .unlimited,
    askHistoryEnabled: Bool = false,
    askHistoryRetention: AskHistoryRetention = .default,
    keyboardHistoryEnabled: Bool = false,
    customInstruction: String = "",
    yenDisplayEnabled: Bool = false,
    yenPerDollar: Decimal? = nil,
    yenPerDollarPublishedOn: CalendarDay? = nil,
    usageStatisticsEnabled: Bool = true,
    modelRetentionMode: ModelRetentionModeSetting = .balanced,
    performanceRetentionAllowed: Bool = false,
    temporaryAudioRetentionHours: Int = AppSettings.defaultTemporaryAudioRetentionHours,
    disabledStyleGroups: [String] = [],
    hudStyle: HUDStyle = .compact,
    hudPlacement: HUDPlacement = .bottom,
    hudSize: HUDSize = .small,
    sessionSoundsEnabled: Bool = true,
    petEnabled: Bool = false,
    petID: String = AppSettings.defaultPetID,
    petSize: PetSize = .medium,
    petPlacement: PetPlacement = .besideHUD,
    petOnlyWhileActive: Bool = false,
    petPosition: PetPosition? = nil,
    spokenSymbolConversionEnabled: Bool = true,
    disabledSpokenSymbols: [String] = [],
    excludedApps: [String] = []
  ) {
    self.maxRecordingDuration = Self.normalizedMaxRecordingDuration(maxRecordingDuration)
    self.recordingTrigger = recordingTrigger
    self.recordingShortcut = recordingShortcut
    self.recordingPressWhileProcessing = recordingPressWhileProcessing
    self.escapeCancelEnabled = escapeCancelEnabled
    self.editModeShortcut = editModeShortcut
    self.translationEnabled = translationEnabled
    self.translationShortcut = translationShortcut
    self.askEnabled = askEnabled
    self.askShortcut = askShortcut
    self.inputMode = inputMode
    self.inputSensitivity = inputSensitivity
    self.cloudSpeechRecognitionEnabled = cloudSpeechRecognitionEnabled
    self.refinementMode = refinementMode
    self.refinementEngine = refinementEngine
    self.cloudRefinementProvider = cloudRefinementProvider
    self.chatGPTRefinementModel = Self.trimmed(chatGPTRefinementModel)
    self.openAIRefinementModel = Self.trimmed(openAIRefinementModel)
    self.cloudRefinementFallbackEnabled = cloudRefinementFallbackEnabled
    self.appStyleOverrides = Self.normalizedOverrides(appStyleOverrides)
    self.siteIdentificationAllowed = siteIdentificationAllowed
    self.siteStyleOverrides = Self.normalizedSiteOverrides(siteStyleOverrides)
    self.refinementModel = Self.normalizedModel(refinementModel)
    self.priceTable = priceTable
    self.monthlyBudget = monthlyBudget
    self.consentState = consentState
    self.historyEnabled = historyEnabled
    self.historyRetention = historyRetention
    self.macHistoryRetention = macHistoryRetention
    self.askHistoryEnabled = askHistoryEnabled
    self.askHistoryRetention = askHistoryRetention
    self.keyboardHistoryRequested = historyEnabled && keyboardHistoryEnabled
    self.customInstruction = customInstruction
    self.yenDisplayEnabled = yenDisplayEnabled
    self.yenPerDollar = Self.normalizedRate(yenPerDollar)
    self.yenPerDollarPublishedOn = yenPerDollarPublishedOn
    self.usageStatisticsEnabled = usageStatisticsEnabled
    self.modelRetentionMode = modelRetentionMode
    self.performanceRetentionAllowed = performanceRetentionAllowed
    self.temporaryAudioRetentionHours = Self.normalizedRetentionHours(temporaryAudioRetentionHours)
    self.disabledStyleGroups = Self.normalizedIdentifiers(disabledStyleGroups)
    self.hudStyle = hudStyle
    self.hudPlacement = hudPlacement
    self.hudSize = hudSize
    self.sessionSoundsEnabled = sessionSoundsEnabled
    self.petEnabled = petEnabled
    self.petID = Self.normalizedPetID(petID)
    self.petSize = petSize
    self.petPlacement = petPlacement
    self.petOnlyWhileActive = petOnlyWhileActive
    self.petPosition = Self.normalizedPetPosition(petPosition)
    self.spokenSymbolConversionEnabled = spokenSymbolConversionEnabled
    self.disabledSpokenSymbols = Self.normalizedIdentifiers(disabledSpokenSymbols)
    self.excludedApps = Self.normalizedExcludedApps(excludedApps)
  }

  /// 前面アプリとサイトからスタイルを選ぶ判定器（CTX-01, CTX-02）。
  /// アプリ別の上書きは既定の対応表に重ね、サイト別の上書きは許可があるときだけ使う
  public var contextStyleResolver: ContextStyleResolver {
    ContextStyleResolver(
      app: AppStyleResolver(
        overrides: appStyleOverrides,
        disabledGroups: Set(disabledStyleGroups.compactMap(AppStyleGroup.init(rawValue:)))),
      site: SiteStyleResolver(
        isSiteIdentificationAllowed: siteIdentificationAllowed, overrides: siteStyleOverrides))
  }

  private static func normalizedMaxRecordingDuration(_ value: Double) -> Double {
    maxRecordingDurationRange.contains(value) ? value : defaultMaxRecordingDuration
  }

  private static func normalizedRetentionHours(_ value: Int) -> Int {
    temporaryAudioRetentionHoursRange.contains(value) ? value : defaultTemporaryAudioRetentionHours
  }

  /// `AppStyleResolver` と同じ規則でキーを正規化する
  private static func normalizedOverrides(
    _ overrides: [String: RefinementStyle]
  ) -> [String: RefinementStyle] {
    AppStyleResolver.normalizedKeys(overrides)
  }

  /// `SiteStyleResolver` と同じ規則でキーを正規化する。正規化できないキーは除き、
  /// 正規化後に重なるキーは Unicode スカラー順で先のキーの値を採る
  private static func normalizedSiteOverrides(
    _ overrides: [String: RefinementStyle]
  ) -> [String: RefinementStyle] {
    var result: [String: RefinementStyle] = [:]
    for key in overrides.keys.sorted() {
      guard let host = SiteHost(host: key), result[host.rawValue] == nil else { continue }
      result[host.rawValue] = overrides[key]
    }
    return result
  }

  private static func normalizedModel(_ model: String) -> String {
    let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? defaultRefinementModel : trimmed
  }

  private static func trimmed(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// ペットの識別子の正規化。前後の空白を除き、空なら既定のペットにする
  private static func normalizedPetID(_ id: String) -> String {
    let trimmed = trimmed(id)
    return trimmed.isEmpty ? defaultPetID : trimmed
  }

  /// ペットの位置の正規化。有限でない値は動かしていない（`nil`）にする
  private static func normalizedPetPosition(_ position: PetPosition?) -> PetPosition? {
    guard let position, position.isFinite else { return nil }
    return position
  }

  /// 識別子の一覧（記号の名前・区分）の正規化。前後の空白を除き、空の値と重複を除いて並べる
  private static func normalizedIdentifiers(_ names: [String]) -> [String] {
    Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
      .sorted()
  }

  private static func normalizedExcludedApps(_ apps: [String]) -> [String] {
    var seen: Set<String> = []
    return apps.filter { app in
      let key = app.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return !key.isEmpty && seen.insert(key).inserted
    }
  }
}

// MARK: - 文字列表現

// カスタム指示（利用者が書いた文）と、サイト別のスタイル上書きのホスト名（閲覧先, CTX-03）をログに出さないよう、
// 文字列表現とリフレクションでは文字数・件数だけを出す。ほかの項目はそのまま出す（秘密情報の項目は持たない）。
// `String(reflecting:)` は `description` を使う（`RefinementRequest` と同じ書き方）。保存形式（Codable）は変えない
extension AppSettings: CustomStringConvertible, CustomReflectable {
  public var description: String {
    let fields = Self.mirrorChildren(of: self).map { "\($0.label ?? ""): \($0.value)" }
    return "AppSettings(\(fields.joined(separator: ", ")))"
  }

  public var customMirror: Mirror {
    Mirror(self, children: Self.mirrorChildren(of: self))
  }

  private static func mirrorChildren(of settings: AppSettings) -> [Mirror.Child] {
    [
      ("version", settings.version),
      ("maxRecordingDuration", settings.maxRecordingDuration),
      ("recordingTrigger", settings.recordingTrigger),
      ("recordingShortcut", settings.recordingShortcut as Any),
      ("recordingPressWhileProcessing", settings.recordingPressWhileProcessing),
      ("escapeCancelEnabled", settings.escapeCancelEnabled),
      ("editModeShortcut", settings.editModeShortcut as Any),
      ("translationEnabled", settings.translationEnabled),
      ("translationShortcut", settings.translationShortcut as Any),
      ("translationPreferences", settings.translationPreferences),
      ("askEnabled", settings.askEnabled),
      ("askShortcut", settings.askShortcut as Any),
      ("askPreferences", settings.askPreferences),
      ("inputMode", settings.inputMode),
      ("inputSensitivity", settings.inputSensitivity),
      ("cloudSpeechRecognitionEnabled", settings.cloudSpeechRecognitionEnabled),
      ("refinementMode", settings.refinementMode),
      ("refinementEngine", settings.refinementEngine),
      ("cloudRefinementProvider", settings.cloudRefinementProvider),
      ("chatGPTRefinementModel", settings.chatGPTRefinementModel),
      ("openAIRefinementModel", settings.openAIRefinementModel),
      ("cloudRefinementFallbackEnabled", settings.cloudRefinementFallbackEnabled),
      ("appStyleOverrides", settings.appStyleOverrides),
      ("siteIdentificationAllowed", settings.siteIdentificationAllowed),
      ("siteStyleOverrides", settings.siteStyleOverrides.count),
      ("refinementModel", settings.refinementModel),
      ("priceTable", settings.priceTable),
      ("monthlyBudget", settings.monthlyBudget as Any),
      ("consentState", settings.consentState),
      ("historyEnabled", settings.historyEnabled),
      ("keyboardHistoryEnabled", settings.keyboardHistoryEnabled),
      ("customInstructionLength", settings.customInstruction.count),
      ("yenDisplayEnabled", settings.yenDisplayEnabled),
      ("yenPerDollar", settings.yenPerDollar as Any),
      ("yenPerDollarPublishedOn", settings.yenPerDollarPublishedOn as Any),
      ("historyRetention", settings.historyRetention),
      ("macHistoryRetention", settings.macHistoryRetention),
      ("askHistoryEnabled", settings.askHistoryEnabled),
      ("askHistoryRetention", settings.askHistoryRetention),
      ("usageStatisticsEnabled", settings.usageStatisticsEnabled),
      ("modelRetentionMode", settings.modelRetentionMode),
      ("performanceRetentionAllowed", settings.performanceRetentionAllowed),
      ("temporaryAudioRetentionHours", settings.temporaryAudioRetentionHours),
      ("disabledStyleGroups", settings.disabledStyleGroups),
      ("hudStyle", settings.hudStyle),
      ("hudPlacement", settings.hudPlacement),
      ("hudSize", settings.hudSize),
      ("sessionSoundsEnabled", settings.sessionSoundsEnabled),
      ("petEnabled", settings.petEnabled),
      ("petID", settings.petID),
      ("petSize", settings.petSize),
      ("petPlacement", settings.petPlacement),
      ("petOnlyWhileActive", settings.petOnlyWhileActive),
      ("petPosition", settings.petPosition as Any),
      ("spokenSymbolConversionEnabled", settings.spokenSymbolConversionEnabled),
      ("disabledSpokenSymbols", settings.disabledSpokenSymbols),
      ("excludedApps", settings.excludedApps),
    ]
  }
}

// MARK: - Codable

extension AppSettings: Codable {
  enum CodingKeys: String, CodingKey, CaseIterable {
    case version
    case maxRecordingDuration
    case recordingTrigger
    case recordingShortcut
    case recordingPressWhileProcessing
    case escapeCancelEnabled
    case editModeShortcut
    case translationEnabled
    case translationShortcut
    case translationPreferences
    case askEnabled
    case askShortcut
    case askPreferences
    case inputMode
    case inputSensitivity
    case cloudSpeechRecognitionEnabled
    case refinementMode
    case refinementEngine
    case cloudRefinementProvider
    case chatGPTRefinementModel
    case openAIRefinementModel
    case cloudRefinementFallbackEnabled
    case appStyleOverrides
    case siteIdentificationAllowed
    case siteStyleOverrides
    case refinementModel
    case priceTable
    case monthlyBudget
    case consentState
    case historyEnabled
    case historyRetention
    case macHistoryRetention
    case askHistoryEnabled
    case askHistoryRetention
    case keyboardHistoryEnabled
    case customInstruction
    case yenDisplayEnabled
    case yenPerDollar
    case yenPerDollarPublishedOn
    case usageStatisticsEnabled
    case modelRetentionMode
    case performanceRetentionAllowed
    case temporaryAudioRetentionHours
    case disabledStyleGroups
    case hudStyle
    case hudPlacement
    case hudSize
    case sessionSoundsEnabled
    case petEnabled
    case petID
    case petSize
    case petPlacement
    case petOnlyWhileActive
    case petPosition
    case spokenSymbolConversionEnabled
    case disabledSpokenSymbols
    case excludedApps
  }

  /// 失敗しない。読めない値は項目ごとに既定値へ戻し、未知の版（現在より新しい・1 未満・数値でない）は
  /// すべて既定値で復元する。版番号がない保存値は版 1 として読む
  public init(from decoder: any Decoder) {
    guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
      self.init()
      return
    }
    let version: Int?
    if container.contains(.version) {
      version = try? container.decode(Int.self, forKey: .version)
    } else {
      version = 1
    }

    // 移行の入口。版を上げるときは、旧版の値をここで現在の形に読み替える
    switch version {
    case 1:
      self.init(decodingVersion1From: container)
      // 旧既定のモデル名だけ新しい既定値に置き換える（AI-07）。版 2 で利用者が選んだ値は書き換えない
      if refinementModel == Self.version1DefaultRefinementModel {
        refinementModel = Self.defaultRefinementModel
      }
    case 2:
      self.init(decodingVersion2From: container)
    default:
      self.init()
    }
  }

  /// 版 1 の項目だけを読み、版 2 で追加した項目は既定値にする
  private init(decodingVersion1From container: KeyedDecodingContainer<CodingKeys>) {
    func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
      Self.decodedValue(type, key, in: container)
    }
    self.init(
      maxRecordingDuration: value(Double.self, .maxRecordingDuration)
        ?? Self.defaultMaxRecordingDuration,
      refinementEngine: value(RefinementEngine.self, .refinementEngine) ?? .localBasic,
      appStyleOverrides: Self.decodeOverrides(from: container, forKey: .appStyleOverrides),
      refinementModel: value(String.self, .refinementModel) ?? Self.defaultRefinementModel,
      priceTable: value(PriceTableSetting.self, .priceTable) ?? .empty,
      monthlyBudget: value(MonthlyBudgetSetting.self, .monthlyBudget),
      // 読めない同意は未同意に倒す（AC-06）
      consentState: value(ConsentState.self, .consentState) ?? ConsentState(),
      historyEnabled: value(Bool.self, .historyEnabled) ?? false,
      excludedApps: Self.decodeExcludedApps(from: container))
  }

  /// 版 1 の項目に、版 2 で追加した項目を加えて読む。読めない項目は既定値にする
  private init(decodingVersion2From container: KeyedDecodingContainer<CodingKeys>) {
    func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
      Self.decodedValue(type, key, in: container)
    }
    // 版 1 の項目を読む。版 2 で追加した項目はここで既定値になり、読めなければその既定値を残す
    self.init(decodingVersion1From: container)
    recordingTrigger =
      value(ShortcutTriggerMode.self, .recordingTrigger) ?? recordingTrigger
    // 読めないショートカットは未設定に戻す（割り当てを推測で作らない）
    recordingShortcut = value(KeyCombination.self, .recordingShortcut)
    // 読めない・ない処理中の押下の動作は何もしない（REC-06）、Esc でのキャンセルはする（既定）に戻す
    if let press = value(ShortcutPressWhileProcessing.self, .recordingPressWhileProcessing) {
      recordingPressWhileProcessing = press
    }
    escapeCancelEnabled = value(Bool.self, .escapeCancelEnabled) ?? escapeCancelEnabled
    // 読めない・ない Edit Mode のショートカットは未割り当てに戻す（AC-14。割り当てを推測で作らない）
    editModeShortcut = value(KeyCombination.self, .editModeShortcut)
    // 読めない・ない値はオフ・未割り当て（既定, #438）で読む
    translationEnabled = value(Bool.self, .translationEnabled) ?? false
    translationShortcut = value(KeyCombination.self, .translationShortcut)
    // 読めない・ない値は既定（#441）で読む。項目ごとに読めない値は既定値に戻す
    translationPreferences =
      value(TranslationPreferences.self, .translationPreferences) ?? translationPreferences
    askEnabled = value(Bool.self, .askEnabled) ?? false
    askShortcut = value(KeyCombination.self, .askShortcut)
    // 読めない・ない値は既定（#446）で読む。項目ごとに読めない値は既定値に戻す
    askPreferences = value(AskPreferences.self, .askPreferences) ?? askPreferences
    inputMode = value(InputMode.self, .inputMode) ?? inputMode
    // 読めない・ない・知らない値は標準（1倍, 既定）で読む（REC-07）
    inputSensitivity = value(InputSensitivity.self, .inputSensitivity) ?? inputSensitivity
    // 読めない・ない値は無効に倒す（#188。明示的に選んだときだけクラウド STT を使う）
    cloudSpeechRecognitionEnabled =
      value(Bool.self, .cloudSpeechRecognitionEnabled) ?? cloudSpeechRecognitionEnabled
    refinementMode = value(RefinementModeSetting.self, .refinementMode) ?? refinementMode
    // 読めない・ない送信先は Claude に倒す（#50。Sign in with ChatGPT は明示的に選んだときだけ）
    cloudRefinementProvider =
      value(CloudRefinementProvider.self, .cloudRefinementProvider) ?? cloudRefinementProvider
    // 初期化子の中では didSet が呼ばれないため、ここで整える
    chatGPTRefinementModel = Self.trimmed(
      value(String.self, .chatGPTRefinementModel) ?? chatGPTRefinementModel)
    openAIRefinementModel = Self.trimmed(
      value(String.self, .openAIRefinementModel) ?? openAIRefinementModel)
    // 読めない・ない値は切り替えないに倒す（AI-04。明示的に選んだときだけ）
    cloudRefinementFallbackEnabled =
      value(Bool.self, .cloudRefinementFallbackEnabled) ?? cloudRefinementFallbackEnabled
    modelRetentionMode =
      value(ModelRetentionModeSetting.self, .modelRetentionMode) ?? modelRetentionMode
    // 読めない許可は未許可に倒す
    performanceRetentionAllowed =
      value(Bool.self, .performanceRetentionAllowed) ?? performanceRetentionAllowed
    // 初期化子の中では didSet が呼ばれないため、ここで範囲を確かめる（7章。読めない・範囲外は既定の24時間）
    temporaryAudioRetentionHours = Self.normalizedRetentionHours(
      value(Int.self, .temporaryAudioRetentionHours) ?? temporaryAudioRetentionHours)
    // 読めないサイト単位の識別の許可は未許可に倒す（CTX-02）
    siteIdentificationAllowed =
      value(Bool.self, .siteIdentificationAllowed) ?? siteIdentificationAllowed
    // 初期化子の中では didSet が呼ばれないため、ここで正規化する
    siteStyleOverrides = Self.normalizedSiteOverrides(
      Self.decodeOverrides(from: container, forKey: .siteStyleOverrides))
    // 読めない・ない値は空（すべて有効）で読む（#315）。文字列でない要素だけを除く
    let groupNames =
      (try? container.decodeIfPresent([Lossy<String>].self, forKey: .disabledStyleGroups)) ?? nil
    disabledStyleGroups = Self.normalizedIdentifiers((groupNames ?? []).compactMap(\.value))
    // 読めない・ない・知らない値はコンパクト（既定）で読む（#311）
    hudStyle = value(HUDStyle.self, .hudStyle) ?? hudStyle
    // 読めない・ない・知らない値は既定（下・小さめ）で読む（REC-03）
    hudPlacement = value(HUDPlacement.self, .hudPlacement) ?? hudPlacement
    hudSize = value(HUDSize.self, .hudSize) ?? hudSize
    // 読めない・ない値はオン（既定）で読む（REC-03）
    sessionSoundsEnabled = value(Bool.self, .sessionSoundsEnabled) ?? sessionSoundsEnabled
    // 読めない・ない値は既定（オフ・ねこ・中・HUD の横・待機中も出す）で読む（#317）。
    // 初期化子の中では didSet が呼ばれないため、識別子はここで正規化する
    petEnabled = value(Bool.self, .petEnabled) ?? petEnabled
    petID = Self.normalizedPetID(value(String.self, .petID) ?? petID)
    petSize = value(PetSize.self, .petSize) ?? petSize
    petPlacement = value(PetPlacement.self, .petPlacement) ?? petPlacement
    petOnlyWhileActive = value(Bool.self, .petOnlyWhileActive) ?? petOnlyWhileActive
    // 読めない・ない値は動かしていない（主画面の右下）で読む（#331）
    petPosition = Self.normalizedPetPosition(value(PetPosition.self, .petPosition))
    // 読めない・ない値は、全体はオン・オフにした記号はなし（既定）で読む（TXT-05）。文字列でない要素だけを除く
    spokenSymbolConversionEnabled =
      value(Bool.self, .spokenSymbolConversionEnabled) ?? spokenSymbolConversionEnabled
    let symbolNames =
      (try? container.decodeIfPresent([Lossy<String>].self, forKey: .disabledSpokenSymbols)) ?? nil
    disabledSpokenSymbols = Self.normalizedIdentifiers((symbolNames ?? []).compactMap(\.value))
    // 読めない・ない値はオン（記録する, AI-08 の既定）で読む
    usageStatisticsEnabled = value(Bool.self, .usageStatisticsEnabled) ?? usageStatisticsEnabled
    // 読めない・ない・知らない値は30日（既定, iOS-HIST-03）で読む
    historyRetention = value(InputHistoryRetention.self, .historyRetention) ?? historyRetention
    // 読めない・ない・知らない値は無期限（既定。消さない側に倒す）で読む
    macHistoryRetention =
      value(InputHistoryRetention.self, .macHistoryRetention) ?? macHistoryRetention
    // 読めない・ない値は残さない（既定, ASK-08）・7日（既定）で読む
    askHistoryEnabled = value(Bool.self, .askHistoryEnabled) ?? false
    askHistoryRetention =
      value(AskHistoryRetention.self, .askHistoryRetention) ?? askHistoryRetention
    // 読めない・ない値は出さない（既定, iOS-HIST-04）。履歴が無効なら出さない
    keyboardHistoryEnabled = value(Bool.self, .keyboardHistoryEnabled) ?? false
    // 読めない・ない値は空・表示しない・未設定（#298）
    customInstruction = value(String.self, .customInstruction) ?? ""
    yenDisplayEnabled = value(Bool.self, .yenDisplayEnabled) ?? false
    yenPerDollar = Self.normalizedRate(
      value(String.self, .yenPerDollar).flatMap {
        Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX"))
      })
    yenPerDollarPublishedOn = value(CalendarDay.self, .yenPerDollarPublishedOn)
  }

  /// 正の有限の値だけを使う
  static func normalizedRate(_ rate: Decimal?) -> Decimal? {
    guard let rate, rate > 0, !rate.isNaN else { return nil }
    return rate
  }

  /// 読めない・型が合わない値は `nil`
  private static func decodedValue<T: Decodable>(
    _ type: T.Type, _ key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>
  ) -> T? {
    (try? container.decodeIfPresent(type, forKey: key)) ?? nil
  }

  /// 読めないスタイルの項目だけを除く
  private static func decodeOverrides(
    from container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys
  ) -> [String: RefinementStyle] {
    let entries =
      (try? container.decodeIfPresent(
        [String: Lossy<RefinementStyle>].self, forKey: key)) ?? nil
    return (entries ?? [:]).compactMapValues(\.value)
  }

  /// 文字列でない要素だけを除く
  private static func decodeExcludedApps(
    from container: KeyedDecodingContainer<CodingKeys>
  ) -> [String] {
    let items = (try? container.decodeIfPresent([Lossy<String>].self, forKey: .excludedApps)) ?? nil
    return (items ?? []).compactMap(\.value)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(maxRecordingDuration, forKey: .maxRecordingDuration)
    try container.encode(recordingTrigger, forKey: .recordingTrigger)
    try container.encodeIfPresent(recordingShortcut, forKey: .recordingShortcut)
    try container.encode(recordingPressWhileProcessing, forKey: .recordingPressWhileProcessing)
    try container.encode(escapeCancelEnabled, forKey: .escapeCancelEnabled)
    try container.encodeIfPresent(editModeShortcut, forKey: .editModeShortcut)
    try container.encode(translationEnabled, forKey: .translationEnabled)
    try container.encodeIfPresent(translationShortcut, forKey: .translationShortcut)
    try container.encode(translationPreferences, forKey: .translationPreferences)
    try container.encode(askEnabled, forKey: .askEnabled)
    try container.encodeIfPresent(askShortcut, forKey: .askShortcut)
    try container.encode(askPreferences, forKey: .askPreferences)
    try container.encode(inputMode, forKey: .inputMode)
    try container.encode(inputSensitivity, forKey: .inputSensitivity)
    try container.encode(cloudSpeechRecognitionEnabled, forKey: .cloudSpeechRecognitionEnabled)
    try container.encode(refinementMode, forKey: .refinementMode)
    try container.encode(refinementEngine, forKey: .refinementEngine)
    try container.encode(cloudRefinementProvider, forKey: .cloudRefinementProvider)
    try container.encode(chatGPTRefinementModel, forKey: .chatGPTRefinementModel)
    try container.encode(openAIRefinementModel, forKey: .openAIRefinementModel)
    try container.encode(cloudRefinementFallbackEnabled, forKey: .cloudRefinementFallbackEnabled)
    try container.encode(appStyleOverrides, forKey: .appStyleOverrides)
    try container.encode(siteIdentificationAllowed, forKey: .siteIdentificationAllowed)
    try container.encode(siteStyleOverrides, forKey: .siteStyleOverrides)
    try container.encode(refinementModel, forKey: .refinementModel)
    try container.encode(priceTable, forKey: .priceTable)
    try container.encodeIfPresent(monthlyBudget, forKey: .monthlyBudget)
    try container.encode(consentState, forKey: .consentState)
    try container.encode(historyEnabled, forKey: .historyEnabled)
    try container.encode(historyRetention, forKey: .historyRetention)
    try container.encode(macHistoryRetention, forKey: .macHistoryRetention)
    try container.encode(askHistoryEnabled, forKey: .askHistoryEnabled)
    try container.encode(askHistoryRetention, forKey: .askHistoryRetention)
    try container.encode(keyboardHistoryEnabled, forKey: .keyboardHistoryEnabled)
    try container.encode(customInstruction, forKey: .customInstruction)
    try container.encode(yenDisplayEnabled, forKey: .yenDisplayEnabled)
    // 丸めを避けるため、文字列で保存する
    try container.encode(
      yenPerDollar.map {
        NSDecimalNumber(decimal: $0).description(withLocale: Locale(identifier: "en_US_POSIX"))
      },
      forKey: .yenPerDollar)
    try container.encode(yenPerDollarPublishedOn, forKey: .yenPerDollarPublishedOn)
    try container.encode(usageStatisticsEnabled, forKey: .usageStatisticsEnabled)
    try container.encode(modelRetentionMode, forKey: .modelRetentionMode)
    try container.encode(performanceRetentionAllowed, forKey: .performanceRetentionAllowed)
    try container.encode(temporaryAudioRetentionHours, forKey: .temporaryAudioRetentionHours)
    try container.encode(disabledStyleGroups, forKey: .disabledStyleGroups)
    try container.encode(hudStyle, forKey: .hudStyle)
    try container.encode(hudPlacement, forKey: .hudPlacement)
    try container.encode(hudSize, forKey: .hudSize)
    try container.encode(sessionSoundsEnabled, forKey: .sessionSoundsEnabled)
    try container.encode(petEnabled, forKey: .petEnabled)
    try container.encode(petID, forKey: .petID)
    try container.encode(petSize, forKey: .petSize)
    try container.encode(petPlacement, forKey: .petPlacement)
    try container.encode(petOnlyWhileActive, forKey: .petOnlyWhileActive)
    try container.encodeIfPresent(petPosition, forKey: .petPosition)
    try container.encode(spokenSymbolConversionEnabled, forKey: .spokenSymbolConversionEnabled)
    try container.encode(disabledSpokenSymbols, forKey: .disabledSpokenSymbols)
    try container.encode(excludedApps, forKey: .excludedApps)
  }
}

/// 整形の処理系（AI-03）。整形モード（Raw / Natural / Structured, TXT-01）とは別の設定
public enum RefinementEngine: String, Codable, Hashable, Sendable, CaseIterable {
  /// ローカルのルールベース整形（オフライン, AI-03）
  case localBasic
  /// クラウド AI による整形（Claude / ChatGPT, AI-01, AI-06）。送信には同意が要る（AC-06）
  case cloudAI
}

/// クラウド整形の送信先（AI-01, #50, #58）。整形の処理系（`RefinementEngine`）でクラウド AI を選んだときに使う。
///
/// 保存値は rawValue で、知らない値・読めない値は Claude に倒す（版を上げずに足せる）。
/// Sign in with ChatGPT と OpenAI API キー方式はどちらも OpenAI へ送るが、別の選択肢として持ち、黙って切り替えない（AI-01, S7）
public enum CloudRefinementProvider: String, Codable, Hashable, Sendable, CaseIterable {
  /// Claude API（利用者の API キー）
  case claude
  /// Sign in with ChatGPT（利用者の ChatGPT プランの利用枠, macOS のみ）
  case chatGPTSignIn
  /// OpenAI API キー方式（利用者の OpenAI API キー。トークン課金のため予算の対象, macOS のみ）
  case openAIAPIKey
}

/// 入力モード（2.2節）。
///
/// Edit（v1.1）は入力モードではなく別のショートカットで始める（AC-14）。
/// 保存値は rawValue で、知らない値・読めない値は既定の Instant に倒す（版を上げずに足せる）
public enum InputMode: String, Codable, Hashable, Sendable, CaseIterable {
  /// 録音中に可能な範囲で STT を進め、停止後に最終認識・整形して一括挿入する（MVP 標準）
  case instant
  /// HUD で確定済みと暫定のテキストを区別して表示し、入力欄へは停止後に一括挿入する
  case realtimePreview
  /// 確定済みチャンクを入力欄に逐次書き込む（実験機能・MVP 外, AC-15）。
  /// 対応を確かめたアプリでだけ使い、それ以外では自動で無効にして Instant と同じく停止後に一括挿入する
  case realtimeDirect
}

/// 保存する整形モード（TXT-01）。UtterAI の `RefinementMode` に変換して使う（UtterAI に依存しないため別の型にする）
public enum RefinementModeSetting: String, Codable, Hashable, Sendable, CaseIterable {
  case raw
  case natural
  case structured
}

/// 保存する STT モデルの保持モード（6章）。UtterSpeech の `ModelRetentionMode` に変換して使う
/// （UtterSpeech に依存しないため別の型にする）
public enum ModelRetentionModeSetting: String, Codable, Hashable, Sendable, CaseIterable {
  /// 推論後に原則モデルを解放する（省電力モード）
  case powerSaving
  /// 推論後に短時間保持し、メモリ圧迫・低バッテリーで解放する（標準）
  case balanced
  /// 利用者の許可とメモリの範囲でモデルを保持する（高速モード）
  case performance
}
