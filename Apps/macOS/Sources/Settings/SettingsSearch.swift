import Foundation

/// 「設定を探す」で見つける項目。設定の行の名前と、その行がある分類・まとまりの見出し
///
/// 行は `Settings/Views` の画面に直接書いてあるため、行やまとまりの名前を変えたらここも直す
struct SettingsSearchItem: Hashable, Sendable {
  let tab: SettingsTab
  /// まとまりの見出し（`SettingsCardSection` の `title`）。選んだときにここまでスクロールする
  let section: String
  let title: String
  /// 名前に出てこない言い方（「料金」「サウンド」など）
  var keywords: String = ""

  /// 空白で区切った語がすべて、名前・見出し・分類・ほかの言い方のどれかに含まれる項目。並びは画面の順
  ///
  /// - Parameter hasSpeechModel: 「音声認識モデル」のまとまりを出しているか（音声認識のエンジンを選んでいないビルドでは出さない）
  static func matching(_ query: String, hasSpeechModel: Bool = true) -> [Self] {
    let words = query.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { return [] }
    return all.filter { item in
      if item == speechModel, !hasSpeechModel { return false }
      let text = [item.title, item.section, item.tab.title, item.keywords].joined(separator: " ")
      // 大文字・小文字と全角・半角は区別しない
      return words.allSatisfy {
        text.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) != nil
      }
    }
  }

  static let all: [Self] = general + voiceInput + text + apps + translation + ask + ai + privacy

  private static let general: [Self] = [
    .init(tab: .general, section: "ショートカット", title: "録音", keywords: "キー ホットキー"),
    .init(
      tab: .general, section: "ショートカット", title: "声で編集（Edit Mode）", keywords: "キー ホットキー"),
    .init(tab: .general, section: "ショートカット", title: "翻訳", keywords: "キー ホットキー"),
    .init(tab: .general, section: "ショートカット", title: "気軽に聞く", keywords: "キー ホットキー"),
    .init(
      tab: .general, section: "録音表示", title: "話した言葉を表示する", keywords: "HUD プレビュー 途中の文字"),
    .init(tab: .general, section: "録音表示", title: "録音中の位置", keywords: "HUD 上 下 右下 場所"),
    .init(tab: .general, section: "録音表示", title: "大きさ", keywords: "HUD 幅 小さめ 標準"),
    .init(tab: .general, section: "録音表示", title: "効果音を鳴らす", keywords: "音 サウンド"),
    .init(tab: .general, section: "起動", title: "ログイン時に開く", keywords: "自動起動"),
  ]

  private static let voiceInput: [Self] = [
    .init(tab: .voiceInput, section: "録音", title: "録音のしかた", keywords: "押している間 トグル"),
    .init(tab: .voiceInput, section: "録音", title: "最大録音時間", keywords: "上限 分"),
    .init(tab: .voiceInput, section: "録音", title: "入力感度", keywords: "マイク 音量 小さい声"),
    .init(
      tab: .voiceInput, section: "文字を入れるタイミング", title: "入れ方", keywords: "話しながら まとめて"),
    .init(
      tab: .voiceInput, section: "文字を入れるタイミング", title: "Esc でキャンセルする",
      keywords: "エスケープ 取り消し 中止"),
    .init(
      tab: .voiceInput, section: "文字を入れるタイミング", title: "文字にしている途中でもう一度押したとき",
      keywords: "キャンセル"),
    .init(
      tab: .voiceInput, section: "音声を文字にする場所", title: "場所",
      keywords: "音声認識 クラウド OpenAI この Mac の中"),
    .init(
      tab: .voiceInput, section: "ローカルの音声認識", title: "ローカルの音声認識", keywords: "エンジン"),
    speechModel,
    .init(
      tab: .voiceInput, section: "次の録音への備え", title: "音声認識モデル", keywords: "メモリを多く使うことを許可する 読み込み"),
  ]

  private static let speechModel = Self(
    tab: .voiceInput, section: "音声認識モデル", title: "音声認識モデルの取得と削除",
    keywords: "ダウンロード インストール")

  private static let text: [Self] = [
    .init(tab: .text, section: "文体", title: "文体", keywords: "そのまま 自然に 整理して 整形"),
    .init(
      tab: .text, section: "文章を整える場所", title: "文章を整える場所",
      keywords: "整形 クラウド Claude ChatGPT この Mac の中 失敗したら、もう一方で整え直す 切り替え"),
    .init(
      tab: .text, section: "記号の名前", title: "話した記号の名前を記号にする",
      keywords: "記号ごとのオン・オフ スラッシュ ハイフン ドット"),
    .init(tab: .text, section: "辞書", title: "ユーザー辞書", keywords: "単語 登録 固有名詞"),
  ]

  private static let apps: [Self] = [
    .init(tab: .apps, section: "アプリごとの文体", title: "アプリごとの文体", keywords: "スタイル"),
    .init(
      tab: .apps, section: "サイトごとの文体", title: "サイトごとに文体を変える", keywords: "ブラウザ URL スタイル"),
    .init(
      tab: .apps, section: "種類ごとの文体", title: "種類ごとの文体", keywords: "チャット メール コード スタイル"),
    .init(
      tab: .apps, section: "utter を使わないアプリ", title: "utter を使わないアプリ",
      keywords: "除外 禁止 パスワード"),
  ]

  private static let translation: [Self] = [
    .init(tab: .translation, section: "翻訳", title: "翻訳を使う", keywords: "オン オフ"),
    .init(tab: .translation, section: "訳す先", title: "日本語以外の文", keywords: "言語"),
    .init(tab: .translation, section: "訳す先", title: "日本語の文", keywords: "言語 英語"),
    .init(tab: .translation, section: "訳案", title: "アプリに合わせた言葉づかいにする", keywords: "文体"),
    .init(tab: .translation, section: "訳案", title: "置き換えたら閉じる", keywords: "パネル"),
    .init(tab: .translation, section: "訳案", title: "キーフレーズを出す", keywords: "例文 類語"),
    .init(tab: .translation, section: "調整", title: "AIモデル", keywords: "高速 高精度"),
    .init(tab: .translation, section: "調整", title: "高精度のモデル名", keywords: "Claude"),
    .init(tab: .translation, section: "調整", title: "訳し方", keywords: "翻訳スタイル 直訳 自然"),
    .init(tab: .translation, section: "調整", title: "ヨミガナ（読み仮名）", keywords: "ふりがな"),
    .init(tab: .translation, section: "調整", title: "Enter キーで送信", keywords: "改行 リターン"),
    .init(tab: .translation, section: "履歴", title: "翻訳の履歴を残す", keywords: "残す期間 履歴を消す 削除"),
    .init(tab: .translation, section: "状況（@）", title: "最近使った状況", keywords: "消す 削除"),
  ]

  private static let ask: [Self] = [
    .init(tab: .ask, section: "気軽に聞く", title: "気軽に聞くを使う", keywords: "オン オフ"),
    .init(tab: .ask, section: "質問", title: "質問に使うモデル", keywords: "Claude"),
    .init(tab: .ask, section: "質問", title: "アプリに合わせた言葉づかいで答える", keywords: "文体"),
    .init(tab: .ask, section: "履歴", title: "質問の履歴を残す", keywords: "残す期間 履歴を消す 削除"),
  ]

  private static let ai: [Self] = [
    .init(tab: .ai, section: "今月の料金", title: "今月の料金", keywords: "推定費用 残り 金額"),
    .init(tab: .ai, section: "月の上限", title: "月の上限", keywords: "予算 円 為替レート"),
    .init(tab: .ai, section: "使用量", title: "使用量", keywords: "統計 回数 文字数 グラフ 内訳"),
    .init(
      tab: .ai, section: "Claude API キー", title: "Claude API キー",
      keywords: "APIキー Anthropic"),
    .init(
      tab: .ai, section: SettingsNavigation.claudeConsentSection, title: "Claude へ送ってよいもの",
      keywords: "送信の許可 同意 文章 声で編集 翻訳 質問"),
    .init(
      tab: .ai, section: "ChatGPT（Sign in with ChatGPT）", title: "ChatGPT のアカウント",
      keywords: "サインイン サインアウト ログイン 使うモデル"),
    .init(
      tab: .ai, section: "OpenAI API キー（クラウド音声認識と ChatGPT の API キー方式で共用）", title: "OpenAI API キー",
      keywords: "APIキー ChatGPT"),
    .init(
      tab: .ai, section: "OpenAI へ送ってよいもの", title: "OpenAI へ送ってよいもの",
      keywords: "送信の許可 同意 文章 音声 ChatGPT"),
    .init(tab: .ai, section: "モデル名", title: "文章に使う Claude のモデル名", keywords: "整形"),
    .init(tab: .ai, section: "モデル名", title: "OpenAI の API キーで使うモデル名", keywords: "ChatGPT 整形"),
    .init(
      tab: .ai, section: "モデルの単価（100万トークンあたり・ドル）", title: "モデルの単価",
      keywords: "料金 価格 単価表 更新日"),
  ]

  private static let privacy: [Self] = [
    .init(tab: .privacy, section: "外へ送るもの", title: "外へ送るもの", keywords: "送信 利用状況 音声 許可 同意"),
    .init(
      tab: .privacy, section: "途中で止まったときの音声", title: "途中で止まったときの音声の保存期限",
      keywords: "復旧 削除"),
    .init(tab: .privacy, section: "使用量", title: "使用量を記録する", keywords: "統計 消す 削除"),
    .init(tab: .privacy, section: "履歴", title: "翻訳と質問の履歴", keywords: "残す 保存"),
  ]
}
