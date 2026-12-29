import Testing

@testable import UtterText

struct ProductNameConverterTests {
  @Test(
    "TXT-06: カタカナの製品名を正式な表記にする",
    arguments: [
      ("クラウドフレアでホスティングする", "Cloudflareでホスティングする"),
      ("データベースはクラウドフレアに置く", "データベースはCloudflareに置く"),
      ("バーセルとエレクトロン", "VercelとElectron"),
      ("クラウドフレアワーカーズ", "Cloudflare Workers"),
      ("クロードコードコーデックスアンソロピック", "Claude Code Codex Anthropic"),
      ("ネクストジェーエスで書く", "Next.jsで書く"),
    ])
  func converts(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 普通のカタカナ語・名前以外を含むかたまり・中黒でつながる語は変えない",
    arguments: [
      "サーバーにブラウザでログインする", "ストライプのシャツ", "カーソルをズームする", "アップルパイ",
      "ユーチューバー", "スラックス", "スラックチャンネル", "リアクション", "クロード・モネ", "ギットハブ・コパイロット",
      "`クラウドフレア` を探す", "",
    ])
  func keeps(_ text: String) {
    #expect(ProductNameConverter().convert(text) == text)
  }

  @Test(
    "TXT-06: 普通の語にもなる名前は、開発の話題・手がかりの語・製品名との並びがあれば正式な表記にする",
    arguments: [
      ("ズームとストライプとカーソルを契約した", "ZoomとStripeとCursorを契約した"),
      ("ズームストライプカーソル", "Zoom Stripe Cursor"),
      ("カーソルとクロードコードを使い分ける", "CursorとClaude Codeを使い分ける"),
      ("バーセルにデプロイしてストライプもつなぐ", "VercelにデプロイしてStripeもつなぐ"),
      ("ReactとSupabaseのコードをカーソルで書いた", "ReactとSupabaseのコードをCursorで書いた"),
      ("ストライプの決済を入れる", "Stripeの決済を入れる"),
      ("明日の打ち合わせはズームでやります", "明日の打ち合わせはZoomでやります"),
      ("会議ではズームしか使いません", "会議ではZoomしか使いません"),
      ("会議ではズームさえ使えればよい", "会議ではZoomさえ使えればよい"),
      ("リアクトの実装をカーソル で書く", "Reactの実装をCursor で書く"),
      ("リアクトの実装をカーソル　で書く", "Reactの実装をCursor　で書く"),
      ("カーソルで書く。ギットハブのデプロイは明日", "Cursorで書く。GitHubのデプロイは明日"),
      ("ギットハブのデプロイ後にストライプを導入する", "GitHubのデプロイ後にStripeを導入する"),
      ("ギットハブのデプロイの件をズームで話す", "GitHubのデプロイの件をZoomで話す"),
      ("ルビーリアクトの実装", "Ruby Reactの実装"),
    ])
  func convertsAmbiguousNamesInContext(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 普通の語にもなる名前は、開発の話題でも普通の使い方なら変えず、手がかりが足りないときも変えない",
    arguments: [
      ("リアクトの実装でカーソルを動かすとバグが出る", "Reactの実装でカーソルを動かすとバグが出る"),
      ("フィグマとリアクトの画面をズームして確認する", "FigmaとReactの画面をズームして確認する"),
      ("リアクトの実装でストライプの背景を描く", "Reactの実装でストライプの背景を描く"),
      ("カーソルをズームしてストライプの柄を見る", "カーソルをズームしてストライプの柄を見る"),
      ("会議の資料をズームして見せる", "会議の資料をズームして見せる"),
      ("カーソルが見つからない", "カーソルが見つからない"),
      ("レコードのストライプが好き", "レコードのストライプが好き"),
      ("ズームカーソル", "ズームカーソル"),
      ("カーソルで範囲を選ぶ。ギットハブのデプロイは明日", "カーソルで範囲を選ぶ。GitHubのデプロイは明日"),
      ("会議の資料をズームしながら話す", "会議の資料をズームしながら話す"),
      ("会議の資料はズームすれば読める", "会議の資料はズームすれば読める"),
    ])
  func keepsAmbiguousWords(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 普通の語にもなる名前それぞれを、手がかりがあれば変え、なければ変えない",
    arguments: [
      ("クロードで画面を実装してフィグマと比べる", "クロードが好き"),
      ("リアクトの実装をカーソルで整形する", "カーソルが好き"),
      ("ジェミニの実装とAPIを直す", "ジェミニが好き"),
      ("リニアとギットハブをつなぐ", "リニアが好き"),
      ("パイソンのスクリプトを書く", "パイソンが好き"),
      ("レールウェイに乗り換えてサーバーをデプロイする", "レールウェイが好き"),
      ("ルビーのコードをマージする", "ルビーが好き"),
      ("ラストで書いたコードをバーセルに置く", "ラストが好き"),
      ("ストライプの決済画面の色を変える", "ストライプが好き"),
      ("スイフトで乗換案内アプリを開発してギットハブに置く", "スイフトが好き"),
      ("打ち合わせはズームでカメラオンでお願いします", "ズームが好き"),
    ])
  func convertsEachAmbiguousName(_ inContext: String, _ alone: String) throws {
    let definition = try #require(
      AmbiguousProductName.builtIn.first { alone.hasPrefix($0.reading) })
    let converted = ProductNameConverter().convert(inContext)
    #expect(converted.contains(definition.name))
    #expect(!converted.contains(definition.reading))
    #expect(ProductNameConverter().convert(alone) == alone)
  }

  @Test(
    "TXT-06: 画面の部品・最後の意味で話しているときは、開発の話題でも変えない",
    arguments: [
      "エディタのカーソルが飛ぶ", "エディターのカーソルの後ろに文字を挿入する", "カーソル移動の実装でバグが出た",
      "サーバーにデプロイしたらカーソルが固まる", "会議中に画面のズームが効かない", "会議の写真をズームで撮る",
      "プルリクのバグを直した。ラストのコードレビューをお願いします", "開発も大詰めです。サーバーのラストで実装する機能を決めよう",
    ])
  func keepsOrdinaryWordsInDevelopmentTalk(_ text: String) {
    #expect(ProductNameConverter().convert(text) == text)
  }

  @Test(
    "TXT-06: ほかに確かな製品名があっても、画面の部品の話なら変えない",
    arguments: [
      ("リアクトの実装でカーソルが見えないバグ", "Reactの実装でカーソルが見えないバグ"),
      ("リアクトでズーム機能を実装する", "Reactでズーム機能を実装する"),
      ("リアクトのテーブルをストライプにする実装", "Reactのテーブルをストライプにする実装"),
      ("リアクト、カーソルの実装を直す", "React、カーソルの実装を直す"),
    ])
  func keepsInterfaceWordsNextToNames(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 会社名の一部・普通の使い方の語は、確かな名前でも変えない",
    arguments: [
      "東京エレクトロンの株価が上がった", "日本マイクロソフトの社長", "スケジュールにスラックを持たせる",
      "宅配のドロップボックスに入れる", "すぐにリアクトする",
      "予定にスラックをもたせる", "予定にスラック を 持たせる", "スケジュールにスラックを待たせる",
      "予定にスラックを持っておく", "予定にスラックをもっておく",
    ])
  func keepsOrdinaryUsesOfCertainNames(_ text: String) {
    #expect(ProductNameConverter().convert(text) == text)
  }

  @Test(
    "TXT-06: 認識の時点で英字の製品名と並んでいても変える",
    arguments: [
      ("GitHubとカーソルを契約した", "GitHubとCursorを契約した"),
      ("Claude Code とカーソルを使い分ける", "Claude Code とCursorを使い分ける"),
      ("CursorとStripeとズームを契約した", "CursorとStripeとZoomを契約した"),
    ])
  func countsWrittenNames(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 変えた名前が英数字と隣り合うときは空白を入れる",
    arguments: [
      ("スラックAPIを使う", "Slack APIを使う"),
      ("クロードオーパス4.6", "Claude Opus 4.6"),
      ("AWSクラウドフレア", "AWS Cloudflare"),
      ("クロードオーパス 5", "Claude Opus 5"),
    ])
  func separatesFromAlphanumerics(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: 日本語を含む URL のパス・クエリは変えず、URL の後の文は変える",
    arguments: [
      ("https://example.com/スラック", "https://example.com/スラック"),
      ("https://example.com/資料/スラック を見る", "https://example.com/資料/スラック を見る"),
      ("https://example.com/?q=スラック", "https://example.com/?q=スラック"),
      ("https://example.com/ をスラックに貼る", "https://example.com/ をSlackに貼る"),
      ("https://example.com/docs、スラックに貼る", "https://example.com/docs、Slackに貼る"),
    ])
  func keepsURLs(_ text: String, _ expected: String) {
    #expect(ProductNameConverter().convert(text) == expected)
  }

  @Test("TXT-06: 普通の語にもなる名前は、辞書に同じ表記があっても手がかりを求める")
  func registeredAmbiguousNameNeedsContext() {
    let converter = ProductNameConverter(
      dictionaryTerms: ["Cursor"], termReadings: ["Cursor": "かーそる"])
    #expect(converter.convert("カーソルが重い") == "カーソルが重い")
    #expect(converter.convert("カーソルとクロードコード") == "CursorとClaude Code")
  }

  @Test("TXT-06: 普通の語にもなる名前の表は、確かな名前の表と重ならない")
  func ambiguousTableIsDisjoint() {
    let certain = Set(ProductNameTable.readings.values.flatMap { $0 })
    #expect(certain.isDisjoint(with: AmbiguousProductName.builtIn.map(\.reading)))
  }

  @Test("TXT-06: 記号の変換の全体の設定がオフなら変えない")
  func followsSetting() {
    var settings = SpokenSymbolSettings()
    settings.isEnabled = false
    #expect(ProductNameConverter(settings: settings).convert("バーセル") == "バーセル")
  }

  @Test("TXT-03, TXT-06: 利用者の辞書語（表記・読み）を優先する")
  func prefersUserDictionary() {
    let bySpelling = ProductNameConverter(dictionaryTerms: ["バーセル"])
    #expect(bySpelling.convert("バーセルとスラック") == "バーセルとSlack")
    let byReading = ProductNameConverter(termReadings: ["馬瀬る": "ばーせる"])
    #expect(byReading.convert("バーセルとスラック") == "バーセルとSlack")
    let wholeRun = ProductNameConverter(termReadings: ["Slack・Google": "すらっくぐーぐる"])
    #expect(wholeRun.convert("スラックグーグルとスラック") == "スラックグーグルとSlack")
  }

  @Test("TXT-03, TXT-06: 辞書に同じ読み・同じ表記の語があるときは変える。違う表記の語もあれば変えない")
  func convertsNamesRegisteredInDictionary() {
    let same = ProductNameConverter(
      dictionaryTerms: ["CodeRabbit"], termReadings: ["CodeRabbit": "こーどらびっと"])
    #expect(same.convert("コードラビットに返信する") == "CodeRabbitに返信する")
    let mixed = ProductNameConverter(
      termReadings: ["CodeRabbit": "こーどらびっと", "コード兎": "こーどらびっと"])
    #expect(mixed.convert("コードラビットに返信する") == "コードラビットに返信する")
  }

  @Test(
    "TXT-06: 版を付けて呼ぶ名前は、続く数字の読みも変える。ほかの名前は変えない",
    arguments: [
      ("クロードオーパスファイブ。", "Claude Opus 5。"),
      ("クロードソネットフォーポイントシックス", "Claude Sonnet 4.6"),
      ("クロードハイクファイブテンファイブ", "Claude Haiku 5.5"),
      ("スラックワン", "スラックワン"),
    ])
  func convertsVersions(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test(
    "TXT-06: ラストは、開発の話題で言語としての使い方のときだけ Rust にする",
    arguments: [
      ("ウィンドウズ用です。ラストで書き直すか、エレクトロンか", "Windows用です。Rustで書き直すか、Electronか"),
      ("リアクトの実装、ラストでバグが出た", "Reactの実装、ラストでバグが出た"),
      ("フィグマとリアクト、ラストに確認", "FigmaとReact、ラストに確認"),
      ("ラストで書いた文章", "ラストで書いた文章"),
    ])
  func convertsRustOnlyAsLanguage(_ spoken: String, _ expected: String) {
    #expect(ProductNameConverter().convert(spoken) == expected)
  }

  @Test("TXT-06: 表の読みはカタカナだけで重複がなく、すべて表記に直る")
  func tableIsConsistent() {
    let readings = ProductNameTable.readings.values.flatMap { $0 }
    #expect(Set(readings).count == readings.count)
    for (name, readings) in ProductNameTable.readings {
      for reading in readings {
        #expect(ProductNameConverter().convert(reading) == name)
      }
    }
  }
}
