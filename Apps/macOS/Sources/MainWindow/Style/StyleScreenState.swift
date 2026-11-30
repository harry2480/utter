import Observation
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「スタイル」画面の状態（CTX-01, #316）。
///
/// 既定の対応表の5つの区分（`AppStyleGroup`）ごとに、前面のアプリに合わせて文体を変えるか（オン/オフ）を持つ。
/// 保存は #315 の `AppSettings.disabledStyleGroups` に従い、オフの区分のアプリは文体を変えない（標準）
struct StyleScreenState: Equatable, Sendable {
  /// オフにしている区分
  private(set) var disabledGroups: Set<AppStyleGroup>

  init(settings: AppSettings) {
    disabledGroups = Set(settings.disabledStyleGroups.compactMap(AppStyleGroup.init(rawValue:)))
  }

  /// 区分がオンか（前面のアプリに合わせて文体を変えるか）
  func isEnabled(_ group: AppStyleGroup) -> Bool {
    !disabledGroups.contains(group)
  }

  mutating func setEnabled(_ isEnabled: Bool, for group: AppStyleGroup) {
    if isEnabled {
      disabledGroups.remove(group)
    } else {
      disabledGroups.insert(group)
    }
  }

  /// この画面で変えられる項目だけを `settings` に書いた値。ほかの項目はそのまま。
  /// 知らない区分の識別子（新しい版で足した区分など）は消さずに残す
  func applying(to settings: AppSettings) -> AppSettings {
    var settings = settings
    let known = Set(AppStyleGroup.allCases.map(\.rawValue))
    settings.disabledStyleGroups =
      settings.disabledStyleGroups.filter { !known.contains($0) }
      + disabledGroups.map(\.rawValue)
    return settings
  }
}

extension AppStyleGroup {
  /// スタイル画面に出す区分の名前
  var displayName: String {
    switch self {
    case .chat: "チャット"
    case .mail: "メール"
    case .code: "コード"
    case .terminal: "ターミナル"
    case .document: "文書"
    }
  }

  /// 区分に入るアプリの例
  var appExamples: String {
    switch self {
    case .chat: "Slack・Discord・Teams・メッセージ・LINE など"
    case .mail: "メール・Outlook・Spark・Thunderbird など"
    case .code: "Xcode・VS Code・Cursor・Zed・JetBrains の IDE など"
    case .terminal: "ターミナル・iTerm2・Warp・Ghostty など"
    case .document: "Pages・Word・テキストエディット・メモ・Obsidian・Notion など"
    }
  }

  /// この区分で使う文体（既定の対応表 `AppStyleResolver.builtInGroups` の値）
  var style: RefinementStyle {
    AppStyleResolver.builtInGroups.first { $0.group == self }?.style ?? .standard
  }

  /// 書き方の違いが分かる例（話した言葉と、整形した後の目安）。実際の結果は整形の実行先によって変わる
  var example: (spoken: String, written: String) {
    switch self {
    case .chat:
      ("えーと明日の会議って15時からでいいんだっけ", "明日の会議って15時からでいいんだっけ？")
    case .mail:
      ("明日の会議は15時からに変更になりましたのでよろしくお願いします", "明日の会議は15時からに変更になりました。よろしくお願いいたします。")
    case .code:
      ("ユーズステートでカウントを持ってボタンで増やす", "useState で count を持ち、ボタンで増やす")
    case .terminal:
      ("git status", "git status")
    case .document:
      ("まず目的を説明します次に手順を三つに分けて書きます", "まず目的を説明します。\n次に、手順を3つに分けて書きます。")
    }
  }
}

extension RefinementStyle {
  /// スタイル画面に出す文体の名前
  var styleName: String {
    switch self {
    case .standard: "標準"
    case .concise: "簡潔"
    case .polite: "丁寧"
    case .technical: "技術語を保持"
    case .command: "コマンドを保護"
    case .document: "段落を整形"
    }
  }

  /// スタイル画面に出す文体の説明
  var styleSummary: String {
    switch self {
    case .standard: "話した文体のまま、自然な書き言葉にします"
    case .concise: "くだけた文体のまま短くし、敬語や挨拶を足しません"
    case .polite: "です・ます調の丁寧な文体にそろえます"
    case .technical: "識別子や技術用語の表記を保ちます"
    case .command: "コマンド・オプション・記号を変えず、句点も足しません"
    case .document: "段落の区切りを整え、読みやすい文章にします"
    }
  }
}

/// 「スタイル」画面のモデル（#316）。スイッチを変えたらその場で保存する。
///
/// 保存は `AppSettingsStore` の既存の流れに従い、保存済みの最新の設定に、変えた1項目だけを足して保存する。
/// 文体は録音を始めるたびに設定から読むため、知らせる先はない
@MainActor
@Observable
final class StyleScreenModel {
  private(set) var state: StyleScreenState
  /// 直前の保存に失敗したか。次に保存できたら消える
  private(set) var saveFailed = false

  private let store: AppSettingsStore

  init(store: AppSettingsStore) {
    self.store = store
    state = StyleScreenState(settings: store.load())
  }

  /// 保存済みの値を読み直す（画面を開くたび）。保存の失敗の表示は消す
  func reload() {
    state = StyleScreenState(settings: store.load())
    saveFailed = false
  }

  /// 区分のオン/オフを保存する。画面を開いた後にほかで変わった値を、画面が持っていた古い値で上書きしない
  func setEnabled(_ isEnabled: Bool, for group: AppStyleGroup) {
    let latest = store.load()
    let saved = StyleScreenState(settings: latest)
    var next = saved
    next.setEnabled(isEnabled, for: group)
    guard next != saved else {
      state = saved
      return
    }
    do {
      try store.save(next.applying(to: latest))
    } catch {
      // 保存できなければ画面の値を進めない（保存済みの値と画面がずれないようにする）
      state = saved
      saveFailed = true
      return
    }
    state = next
    saveFailed = false
  }
}
