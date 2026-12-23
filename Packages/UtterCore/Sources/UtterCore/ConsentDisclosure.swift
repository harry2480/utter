/// 同意の画面で、同意対象ごとに示す説明（AC-06, AI-04, CTX-03, 7章）。
///
/// 何を・どこへ送るか、送らないものを、同意対象だけから組み立てる。
/// 発話本文・入力欄の内容・ウィンドウタイトル・URL などの利用者のデータを受け取らないため、説明にそれらが入ることはない。
public struct ConsentDisclosure: Hashable, Sendable {
  /// 同意対象の見出し
  public let title: String
  /// 送る内容
  public let content: String
  /// 送信先
  public let destination: String
  /// 送らないもの（CTX-03）
  public let notSent: [String]
  /// 補足（送る条件など）
  public let note: String?

  /// クラウド AI へ送らない文脈（CTX-03）。スタイル区分と辞書語以外の文脈は送らない
  public static let contextNotSent = ["ウィンドウタイトル", "入力欄の既存本文", "URL"]

  public init(scope: ConsentScope) {
    switch scope {
    case .transmission(.textRefinement(let provider)):
      title = "\(Self.name(of: provider)) で文章を整える"
      content = "話した内容の文字と、文体・文体の区分・辞書の語・カスタム指示（設定したとき）"
      destination = Self.destination(of: provider)
      notSent = ["音声"] + Self.contextNotSent
      note = "文体が「そのまま」のときと Local Basic では送信しません。"
    case .transmission(.speechRecognition):
      title = "クラウド音声認識"
      content = "録音した音声"
      // 送信先は OpenAI の音声認識 API だけ（#188。ほかのクラウド STT は持たない）
      destination = "OpenAI（音声認識 API）"
      notSent = ["辞書語"] + Self.contextNotSent
      note = "文章を整えること・選択テキストの編集への同意とは別の同意です。設定画面でクラウド音声認識を選んだときだけ送信します。"
    case .transmission(.editSelection(let provider)):
      title = "\(Self.name(of: provider)) による選択テキストの編集"
      content = "選択したテキストと、音声による編集の指示・辞書語"
      destination = Self.destination(of: provider)
      notSent = ["音声"] + Self.contextNotSent
      note = "音声入力の文章を整えることへの同意とは別の同意です。"
    case .transmission(.compose(let provider)):
      title = "\(Self.name(of: provider)) による文章作成（話して文章を作る）"
      content = "何を書くかを話した指示の音声認識テキストと、辞書語"
      destination = Self.destination(of: provider)
      notSent = ["音声"] + Self.contextNotSent
      note = "キーボードの鉛筆ボタンで話したときだけ送信します。音声入力の文章を整えることへの同意とは別の同意です。"
    case .transmission(.translation(let provider)):
      title = "\(Self.name(of: provider)) による翻訳"
      content =
        "翻訳するために選んだ・打ったテキストと、訳す先の言語・追い調整の指示（選んだチップ。macOS ではパネルに打った状況（@）も）・辞書語。macOS ではスタイル区分も送ります。言い直しでは前の訳案を、戻し訳では訳案を、続きの質問では原文・訳案・解説とこれまでのやり取り・質問を送ります。macOS でリンク（URL）だけを選んだ・打ったときは、そのリンクを送り、Claude がそのページを読みに行きます"
      destination = Self.destination(of: provider)
      notSent = ["音声", "前面のアプリの名前"] + Self.contextNotSent
      note =
        "翻訳を始めた・訳し直した・言い直し・戻し訳・続きの質問を選んだときだけ送信します。パスワード欄・機密アプリ・除外アプリでは送信しません。リンクのページは、初めて読むときにもう一度確かめます。送らないものの URL は、表示中のページなど前面のアプリの URL です。音声入力の文章を整えること・選択テキストの編集・質問への同意とは別の同意です。"
    case .transmission(.ask(let provider)):
      title = "\(Self.name(of: provider)) への質問"
      content = "聞くパネルに打った質問と、添えると選んだ選択テキスト・クリップボード、同じ会話のこれまでのやり取り、スタイル区分"
      destination = Self.destination(of: provider)
      notSent = ["音声", "前面のアプリの名前"] + Self.contextNotSent
      note =
        "質問を送ったときだけ送信します。選択テキスト・クリップボードは添えると選んだときだけ送ります。パスワード欄・機密アプリ・除外アプリでは送信しません。音声入力の文章を整えること・選択テキストの編集・翻訳への同意とは別の同意です。"
    case .crossProviderFallback:
      title = "別のクラウド AI への自動切り替え"
      content = "文章を整えられなかったときに、同じテキストを別のクラウド AI へ送り直すこと"
      destination = "文章を整えるための送信に同意しているもう一方のクラウド AI"
      notSent = ["音声"] + Self.contextNotSent
      note = "切り替え元と切り替え先の両方で、文章を整えることに同意している場合に限ります。"
    }
  }

  private static func name(of provider: CloudAIProviderKind) -> String {
    switch provider {
    case .claude: "Claude"
    case .chatGPT: "ChatGPT"
    }
  }

  private static func destination(of provider: CloudAIProviderKind) -> String {
    switch provider {
    case .claude: "Anthropic（Claude API）"
    case .chatGPT: "OpenAI"
    }
  }
}
