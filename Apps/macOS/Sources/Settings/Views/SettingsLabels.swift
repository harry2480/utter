import UtterCore
import UtterPersistence

// 設定画面に出す選択肢の名前。

extension RefinementProviderChoice {
  var label: String {
    switch self {
    case .localBasic: "Local Basic（オフライン）"
    case .claude: "Claude API"
    case .chatGPTSignIn: "ChatGPT（Sign in with ChatGPT。ChatGPT プランを使う）"
    case .openAIAPIKey: "ChatGPT（OpenAI API キー方式。API の利用料がかかる）"
    }
  }
}

extension HUDStyle {
  var label: String {
    switch self {
    case .compact: "コンパクト（波形と経過時間・状態だけ）"
    case .detailed: "詳細（途中の文字・処理の段階・チップも出す）"
    }
  }
}

extension HUDPlacement {
  var label: String {
    switch self {
    case .top: "上（メニューバーの下）"
    case .bottom: "下（Dock の上）"
    case .bottomTrailing: "右下の隅"
    }
  }
}

extension HUDSize {
  var label: String {
    switch self {
    case .small: "小さめ（幅 240）"
    case .standard: "標準（幅 300）"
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
    case .toggle: "Toggle（押して開始、もう一度押して停止）"
    case .pushToTalk: "Push-to-talk（押している間だけ録音）"
    }
  }
}

extension ShortcutPressWhileProcessing {
  var label: String {
    switch self {
    case .ignore: "何もしない"
    case .confirmCancel: "キャンセルするか確認する"
    }
  }
}

extension InputMode {
  var label: String {
    switch self {
    case .instant: "Instant（停止後にまとめて入力）"
    case .realtimePreview: "Realtime Preview（HUD に途中経過を表示）"
    case .realtimeDirect: "Realtime Direct（実験機能。確定した部分から入力欄へ入力）"
    }
  }
}

extension ModelRetentionModeSetting {
  var label: String {
    switch self {
    case .powerSaving: "省電力（使うたびに解放）"
    case .balanced: "バランス（短時間保持・標準）"
    case .performance: "高速（許可とメモリの範囲で保持）"
    }
  }
}

extension RefinementStyle {
  var label: String {
    switch self {
    case .standard: "標準"
    case .concise: "簡潔（チャット）"
    case .polite: "丁寧（メール）"
    case .technical: "技術語を保持（IDE）"
    case .command: "コマンドを保護（ターミナル）"
    case .document: "段落を整形（文書）"
    }
  }
}
