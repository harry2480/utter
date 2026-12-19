import OSLog

/// アプリのログ（OSLog の `Logger`）と、どこに出してどこに出さないかの方針。
///
/// 失敗したときに原因を追えるよう、1回の操作の要所には必ず残す。一方で、細かい出来事を全部残すと
/// 重くなり、肝心の行も埋もれるため、次のように分ける。
///
/// ## 出す（`notice`。端末に残り、後から `scripts/show-logs.sh` で読める）
/// 1. 1回の操作の始まりと終わり: 音声入力のセッション（録音・認識・整形・挿入）、翻訳、質問、Edit Mode、
///    クラウドへの送信。1回の操作で数行に収める
/// 2. 失敗・送らなかった理由・ローカルへの退避・プレビューへの退避: 理由の区分（enum の case 名）
/// 3. 外とのやり取りの結果: HTTP の状態、応答の終わり方、トークン数、かかった時間（UtterAI の `AILog`）
/// 4. 応答を使えなかったときの応答の形: 区切りの名前・数・文字数
/// 5. 起きるはずのない失敗（保存できない・設定の誤り）は `error`
///
/// ## 出さない
/// - 繰り返し起きる細かい出来事: 音声の断片、音量、ストリームの断片、途中の認識結果、HUD の再描画、
///   タイマー、マウス・キーの入力、ウィンドウの移動
/// - 成功するのが当たり前の、操作の内側の細かい手順（設定の読み込み・画面の切り替えなど）
/// - 本文・音声・URL・辞書語・API キー・トークン・ウィンドウタイトル・アプリの名前や bundle ID（プライバシー）。
///   文字数・件数・case 名・真偽・経過時間だけを残す
///
/// `privacy: .public` は、case 名（本文を持たない enum）・数・真偽にだけ付ける。本文を持つ型は補間しない。
/// サブシステムは、アプリが `utter.mac`、パッケージが `utter.ai` など、どれも `utter.` で始める
enum AppLog {
  /// 音声入力のセッション（録音・認識・整形）
  static let session = Logger(subsystem: "utter.mac", category: "session")
  /// 入力欄への挿入
  static let insertion = Logger(subsystem: "utter.mac", category: "insertion")
  /// 翻訳ウィンドウ
  static let translation = Logger(subsystem: "utter.mac", category: "translation")
  /// 気軽に聞く
  static let ask = Logger(subsystem: "utter.mac", category: "ask")
  /// Edit Mode
  static let editMode = Logger(subsystem: "utter.mac", category: "editMode")
  /// 設定・保存・為替レートなど
  static let settings = Logger(subsystem: "utter.mac", category: "settings")
  /// ペット
  static let pet = Logger(subsystem: "utter.mac", category: "pet")
  /// 自動更新
  static let update = Logger(subsystem: "utter.mac", category: "update")

  /// 本文を持たない値（case 名だけの enum など）を、モジュール名を除いてログ向けの短い文字列にする。
  /// 本文・URL を持つ型には使わない
  static func label(_ value: some Sendable) -> String {
    var text = String(describing: value)
    // アプリのモジュール名は `utter`（PRODUCT_NAME）、テストでは `UtterMacTests`
    for module in [
      "UtterAI.", "UtterCore.", "UtterText.", "UtterSpeech.", "UtterPersistence.",
      "UtterMacTests.", "utter.",
    ] {
      text = text.replacingOccurrences(of: module, with: "")
    }
    return text
  }

  /// 経過時間をミリ秒の整数にする
  static func milliseconds(_ duration: Duration) -> Int {
    Int((duration / .milliseconds(1)).rounded())
  }
}
