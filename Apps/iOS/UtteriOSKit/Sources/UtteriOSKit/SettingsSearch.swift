import Foundation
import UtterCore

/// 設定画面の検索（iOS-10）。項目の名前と、その先の画面にある設定の名前から探す。
///
/// 大文字・小文字、全角・半角、ひらがな・カタカナの違いは見ない（「apiきー」で「API キー」が見つかる）。
/// 空白で区切った語は、すべてを含む項目だけを出す
public struct SettingsSearchEntry<ID: Hashable & Sendable>: Sendable, Identifiable {
  public let id: ID
  /// 一覧に出す名前
  public let title: String
  /// 名前のほかに探す語（その先の画面にある設定の名前など）
  public let keywords: [String]

  public init(id: ID, title: String, keywords: [String] = []) {
    self.id = id
    self.title = title
    self.keywords = keywords
  }

  /// 検索の語に合うか。語が空なら合う
  public func matches(_ query: String) -> Bool {
    let terms = query.split(whereSeparator: \.isWhitespace).map { Self.normalize(String($0)) }
    guard !terms.isEmpty else { return true }
    let haystack = ([title] + keywords).map(Self.normalize)
    return terms.allSatisfy { term in haystack.contains { $0.contains(term) } }
  }

  /// 比べるための形にする。空白を取り、ひらがなをカタカナに、全角を半角に、大文字を小文字にそろえる
  static func normalize(_ text: String) -> String {
    let katakana = text.applyingTransform(.hiraganaToKatakana, reverse: false) ?? text
    let folded = katakana.folding(
      // 濁点・半濁点は区別する（「ハ」で「バ」「パ」まで出さない）
      options: [.caseInsensitive, .widthInsensitive],
      locale: Locale(identifier: "ja_JP"))
    return folded.filter { !$0.isWhitespace }
  }
}

extension Array {
  /// 検索の語に合う項目だけを、並びを変えずに返す
  public func matching<ID>(_ query: String) -> [SettingsSearchEntry<ID>]
  where Element == SettingsSearchEntry<ID> {
    filter { $0.matches(query) }
  }
}

/// 設定画面のグループ（iOS-10）。並びは画面の並び
public enum SettingsGroup: CaseIterable, Sendable, Hashable {
  case usage, keyboard, refinement, translation, speech, other

  /// 見出し
  public var title: String {
    switch self {
    case .usage: "使用量"
    case .keyboard: "キーボード"
    case .refinement: "文章を整える（Claude）"
    case .translation: "翻訳"
    case .speech: "音声認識"
    case .other: "その他"
    }
  }

  /// 見出しのほかに、グループの項目すべてで探せる語
  var keywords: [String] {
    switch self {
    case .refinement: ["整形", "Claude"]
    case .usage, .keyboard, .translation, .speech, .other: []
    }
  }

  /// グループの項目。並びは画面の並び
  public var items: [SettingsItem] {
    SettingsItem.allCases.filter { $0.group == self }
  }
}

/// ビルドの設定によって、その先の画面に出ない設定（iOS-10）。出ない設定の名前では探せないようにする
public struct SettingsSearchAvailability: Sendable, Hashable {
  /// 入力履歴の画面の「キーボードに履歴を出す」（App Group を設定したときだけ）
  public var keyboardHistory: Bool
  /// 音声認識の画面のモデルの取得（取得できるモデルがあるエンジンのときだけ）
  public var speechModel: Bool

  public init(keyboardHistory: Bool = true, speechModel: Bool = true) {
    self.keyboardHistory = keyboardHistory
    self.speechModel = speechModel
  }
}

/// 設定画面の項目（iOS-10）。並びは画面の並び。検索の結果にも同じ行を出す
public enum SettingsItem: CaseIterable, Sendable, Hashable {
  case usage
  case standby, keyboardInput, customTab, theme, history
  case apiKey, consent, refinement, yen
  case translation
  case speech
  case restartSetup, signing

  public var group: SettingsGroup {
    switch self {
    case .usage: .usage
    case .standby, .keyboardInput, .customTab, .theme, .history: .keyboard
    case .apiKey, .consent, .refinement, .yen: .refinement
    case .translation: .translation
    case .speech: .speech
    case .restartSetup, .signing: .other
    }
  }

  /// 一覧に出す名前
  public var title: String {
    switch self {
    case .usage: "使用量"
    case .standby: "キーボードの録音"
    case .keyboardInput: "文字入力（入力方式・ライブ変換・学習）"
    case .customTab: "カスタムタブ"
    case .theme: "着せ替え"
    case .history: "履歴を残す"
    case .apiKey: "API キー"
    case .consent: "送信の同意"
    case .refinement: "モデル・月の予算・単価表"
    case .yen: "円での表示"
    case .translation: "翻訳の設定"
    case .speech: "認識モデル"
    case .restartSetup: "準備をやり直す"
    case .signing: "署名の期限"
    }
  }

  /// 名前のほかに探す語。その先の画面の題・見出し・トグルなどの名前を置く（画面の文言を変えたらここも直す）。
  /// ビルドの設定で出ない設定の名前は除く
  func keywords(_ availability: SettingsSearchAvailability = .init()) -> [String] {
    switch self {
    case .history where !availability.keyboardHistory:
      ["入力履歴", "保存期間", "履歴をすべて削除", "すべて削除", "削除", "コピー", "話したまま", "認識したまま"]
    case .speech where !availability.speechModel:
      ["音声認識の設定", "音声認識", "エンジン"]
    default:
      allKeywords
    }
  }

  /// 出せる設定がすべてそろっているときの語
  private var allKeywords: [String] {
    switch self {
    case .usage:
      [
        "使用量と費用", "料金", "使った金額（目安）", "月末の見込み（目安）", "月の上限", "上限までの残り（目安）", "料金の移り変わり",
        "料金の内訳（用途ごと）", "料金の内訳（送信先ごと）", "料金の内訳（モデルごと）", "推定費用", "予算", "統計", "期間", "音声入力の文字数", "文字数",
        "過去30日", "グラフ", "トークン", "円",
      ]
    case .standby:
      [
        "待機", "文章の入れ方", "話しながら入れる", "止めたら", "止めた後の入れ方", "停止後の挿入", "自動で入れる", "確かめて入れる", "待機を終えるまで",
        "無操作で終える",
        "閉じても録音を続ける", "マイク",
      ]
    case .keyboardInput:
      ["文字入力", "入力方式", "フリック", "ローマ字", "ライブ変換", "学習", "学習する", "学習を消す"]
    case .customTab:
      [
        "カスタムタブ", "タブを足す", "タブの名前", "キー", "配列", "行", "列", "働き", "入れる文字", "キーに出す文字",
        "フリック",
      ]
    case .theme:
      [
        "使う着せ替え", "作った着せ替え", "着せ替えを足す", "テーマ", "名前", "背景", "背景の画像", "画像", "色", "文字のキー", "キーの文字",
        "削除・改行などのキー", "背景の画像を外す",
      ]
    case .history:
      [
        "入力履歴", "保存期間", "キーボードに履歴を出す", "履歴をすべて削除", "すべて削除", "削除", "コピー",
        "話したまま", "認識したまま",
      ]
    case .apiKey:
      ["Claude API キー", "状態", "保存", "削除"]
    case .consent:
      // 同意の画面の行の見出し（整形・文章作成）は同意の画面と同じ文言から作る
      // 前の呼び名（文章整形・Compose）でも探せるようにする
      ["クラウド送信の同意", "クラウド", "送る内容", "送信先", "送らないもの", "文章整形", "文章作成", "Compose"]
        + ConsentScreenState(additionalScopes: ConsentScreenState.iOSScopes).rows.map(
          \.disclosure.title)
    case .refinement:
      [
        "文章を整える設定と予算", "整形と予算", "処理系", "文章を整えるモデル名", "整形用モデル名", "モデル名", "月次予算", "月次予算を設定する", "上限",
        "通貨",
        "今月の推定費用", "推定費用", "予算の推定の残り", "使用量の統計", "使用量と費用の統計", "使用量", "統計を記録する", "統計を消す",
        "トークン", "単価表", "単価", "入力", "出力", "単価を追加", "更新日", "単価表の更新日", "今日の日付を入れる", "記号の名前",
        "話した記号の名前を記号にする",
      ]
    case .yen:
      ["円での表示", "円も並べて表示", "円", "ドル", "レート", "為替"]
    case .translation:
      [
        "訳す先の既定", "訳す先", "AIモデル", "高速", "高精度", "訳し方", "翻訳スタイル", "直訳", "自然", "ヨミガナ", "ひらがな",
        "カタカナ", "キーフレーズを出す", "キーフレーズ", "翻訳の履歴を残す", "翻訳の履歴", "保持期間", "履歴をすべて削除",
        "送信の同意", "共有から翻訳", "共有", "utter で翻訳",
      ]
    case .speech:
      ["音声認識の設定", "音声認識", "エンジン", "音声認識モデル", "状態", "モデルを取得"]
    case .restartSetup:
      ["準備", "セットアップ"]
    case .signing:
      ["署名", "期限"]
    }
  }

  /// 検索の対象。項目の名前と語に、グループの見出しと語を足す
  public func searchEntry(_ availability: SettingsSearchAvailability = .init())
    -> SettingsSearchEntry<SettingsItem>
  {
    SettingsSearchEntry(
      id: self, title: title, keywords: [group.title] + group.keywords + keywords(availability))
  }

  /// すべての項目の検索の対象。並びは画面の並び
  public static func searchEntries(_ availability: SettingsSearchAvailability = .init())
    -> [SettingsSearchEntry<SettingsItem>]
  {
    allCases.map { $0.searchEntry(availability) }
  }
}
