import UtterCore
import UtterPersistence

// 設定画面に出す選択肢の名前。

extension RefinementProviderChoice {
  var label: String {
    switch self {
    case .localBasic: "この Mac の中（無料）"
    case .claude: "Claude（使ったぶんの料金がかかる）"
    case .chatGPTSignIn: "ChatGPT（いまの ChatGPT プランで使う）"
    case .openAIAPIKey: "ChatGPT（API キー。使ったぶんの料金がかかる）"
    }
  }
}

extension HUDPlacement {
  var label: String {
    switch self {
    case .top: "画面の上"
    case .bottom: "画面の下"
    case .bottomTrailing: "右下の隅"
    }
  }
}

extension HUDSize {
  var label: String {
    switch self {
    case .small: "小さめ"
    case .standard: "標準"
    }
  }
}

extension InputSensitivity {
  var label: String {
    switch self {
    case .standard: "標準"
    case .high: "高め（2倍）"
    case .maximum: "最大（4倍）"
    }
  }
}

extension RefinementModeSetting {
  var label: String {
    switch self {
    case .raw: "そのまま（整形せず、認識した文を入れる）"
    case .natural: "自然な文（句読点を補い、フィラーを除く）"
    case .structured: "箇条書き・段落（列挙を箇条書きにし、話題ごとに段落を分ける）"
    }
  }
}

extension ShortcutTriggerMode {
  var label: String {
    switch self {
    case .toggle: "押して開始、もう一度押して停止"
    case .pushToTalk: "押している間だけ録音"
    }
  }
}

extension ShortcutPressWhileProcessing {
  var label: String {
    switch self {
    case .ignore: "何もしない"
    case .confirmCancel: "キャンセルするか確かめる"
    }
  }
}

extension ModelRetentionModeSetting {
  var label: String {
    switch self {
    case .powerSaving: "省電力（毎回読み込む）"
    case .balanced: "バランス"
    case .performance: "速さを優先（メモリを多く使う）"
    }
  }
}

extension RefinementStyle {
  var label: String {
    switch self {
    case .standard: "標準"
    case .concise: "簡潔（チャット）"
    case .polite: "丁寧（メール）"
    case .technical: "技術語を保つ（IDE）"
    case .command: "コマンドを保つ（ターミナル）"
    case .document: "段落を整える（文書）"
    }
  }
}
