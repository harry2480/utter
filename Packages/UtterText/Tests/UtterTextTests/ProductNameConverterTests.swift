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
