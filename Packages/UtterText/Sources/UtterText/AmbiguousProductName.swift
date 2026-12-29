/// 普通の語・人名にもなる製品名（TXT-06）。発話の中の手がかりがそろったときだけ正式な表記にする。
///
/// 判定の規則は `ProductNameContext`、普通の使い方は `ProductNameUsage` を参照。
struct AmbiguousProductName: Sendable {
  let name: String
  let reading: String
  /// 1つあれば、この名前とみなす語（ズームと「打ち合わせ」）
  var cues: [String] = []
  /// 道具としての言い方。空でなければ、話題の語だけで決めるときに、直後がこのどれかであることを求める
  var usage: [String] = []
  /// 確かな製品名と並んでいるときも、`usage` を求めるか
  var needsUsageInList = false

  /// 「で」だけでは画面の操作（カーソルで範囲を選ぶ）にも当たるため、動詞まで含めて書く
  private static let toolUsage = [
    "で書", "で実装", "で開発", "で整形", "で作", "で直す", "で直し", "で修正", "でコード", "でコーディング", "でレビュー",
    "でリファクタ", "でデバッグ", "を使", "を契約", "を導入", "を入れ", "を開", "を試", "をつな", "もつな", "につな", "と連携", "に課金",
    "のAPI", "の料金",
    "のプラン", "の契約",
  ]

  static let builtIn: [AmbiguousProductName] = [
    .init(name: "Claude", reading: "クロード"),
    .init(name: "Cursor", reading: "カーソル", usage: toolUsage),
    .init(name: "Gemini", reading: "ジェミニ"),
    .init(name: "Linear", reading: "リニア"),
    .init(name: "Python", reading: "パイソン", cues: ["スクリプト"]),
    .init(name: "Railway", reading: "レールウェイ"),
    .init(name: "Ruby", reading: "ルビー"),
    // 「最後」の意味で使うことがずっと多いため、言語としての言い方に限る
    .init(
      name: "Rust", reading: "ラスト",
      usage: ["で書", "で実装", "で開発", "で作り直", "に移植", "に書き換", "に書き直", "製の"],
      needsUsageInList: true),
    .init(
      name: "Stripe", reading: "ストライプ", cues: ["決済", "課金", "サブスク"],
      usage: toolUsage + ["で支払", "で請求"]),
    .init(name: "Swift", reading: "スイフト"),
    .init(
      name: "Zoom", reading: "ズーム",
      cues: ["打ち合わせ", "会議", "ミーティング", "面談", "ウェビナー"],
      usage: toolUsage + ["で話す", "で話し", "で通話", "で録画", "で参加"]),
  ]

  /// 開発の話題とみなすカタカナの語。かたまり全体が同じときだけ数える（レコード・バーコードを「コード」と数えない）
  static let topicWords: Set<String> = [
    "コーディング", "コード", "コミット", "サーバー", "ターミナル", "データベース", "デプロイ", "バグ", "バックエンド",
    "フレームワーク", "プログラミング", "プルリク", "プルリクエスト", "フロントエンド", "ブランチ", "ホスティング", "マージ", "ライブラリ",
    "リファクタリング", "リポジトリ",
  ]

  /// 開発の話題とみなす、カタカナ以外の語
  static let topicPhrases = ["API", "SDK", "開発", "実装", "環境変数"]
}
