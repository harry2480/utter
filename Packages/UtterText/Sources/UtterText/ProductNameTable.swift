/// カタカナに書き起こされた製品名・サービス名・会社名と、正式な表記の組み込みの対応表（TXT-06）。
///
/// いつ変えるかの規則は `ProductNameConverter` を参照。
///
/// 普通の語・人名・地名にもなる名前は入れない（ズーム、ストライプ、カーソル、アップル、アマゾン、ライン、パイソン、
/// スイフト、ルビー、ジェミニ、クロード など）。文脈で決められるものは `AmbiguousProductName` に置き、残りはクラウド整形か利用者の辞書に任せる。
/// 表記ゆれ（クラウドフレア・クラウドフレアー など）は、STT が返しうる書き方を別の読みとして並べる。
public enum ProductNameTable {
  /// 正式な表記ごとの、カタカナの読み
  public static let readings: [String: [String]] = [
    // AI
    "Anthropic": ["アンソロピック", "アンスロピック"],
    "ChatGPT": ["チャットジーピーティー", "チャットジーピーティ"],
    "Claude Code": ["クロードコード"],
    "Claude Haiku": ["クロードハイク"],
    "Claude Opus": ["クロードオーパス"],
    "Claude Sonnet": ["クロードソネット"],
    "CodeRabbit": ["コードラビット"],
    "Codex": ["コーデックス"],
    "GitHub Copilot": ["ギットハブコパイロット"],
    "Hugging Face": ["ハギングフェイス", "ハギングフェース"],
    "OpenAI": ["オープンエーアイ", "オープンエイアイ"],
    "Perplexity": ["パープレキシティ", "パープレキシティー"],
    // クラウド・開発基盤
    "Cloudflare": ["クラウドフレア", "クラウドフレアー", "クラウドフレヤ"],
    "Cloudflare Workers": ["クラウドフレアワーカーズ", "クラウドフレアワーカース"],
    "Datadog": ["データドッグ"],
    "Docker": ["ドッカー"],
    "Firebase": ["ファイアベース", "ファイヤーベース", "ファイヤベース", "ファイアーベース"],
    "GitHub": ["ギットハブ"],
    "GitHub Actions": ["ギットハブアクションズ", "ギットハブアクション"],
    "GitLab": ["ギットラボ"],
    "Kubernetes": ["クバネティス", "クーバネティス", "クバネテス", "クーバネテス"],
    "Netlify": ["ネットリファイ"],
    "PostgreSQL": ["ポストグレスキューエル", "ポストグレエスキューエル"],
    "Supabase": ["スーパベース", "スーパーベース", "スパベース"],
    "Tailscale": ["テイルスケール", "テールスケール"],
    "Terraform": ["テラフォーム"],
    "Vercel": ["バーセル", "ヴァーセル"],
    // 言語・フレームワーク
    "Electron": ["エレクトロン"],
    "JavaScript": ["ジャバスクリプト", "ジャヴァスクリプト"],
    "Next.js": ["ネクストジェーエス", "ネクストジェイエス"],
    "Node.js": ["ノードジェーエス", "ノードジェイエス"],
    "Nuxt": ["ナクスト"],
    "React": ["リアクト"],
    "SwiftUI": ["スイフトユーアイ"],
    "Tailwind CSS": ["テイルウィンドシーエスエス", "テールウィンドシーエスエス"],
    "TypeScript": ["タイプスクリプト"],
    "Xcode": ["エックスコード"],
    // アプリ・サービス
    "Discord": ["ディスコード"],
    "Dropbox": ["ドロップボックス"],
    "Figma": ["フィグマ"],
    "Google": ["グーグル"],
    "Google Chrome": ["グーグルクローム"],
    "Google Drive": ["グーグルドライブ"],
    "Instagram": ["インスタグラム"],
    "Microsoft": ["マイクロソフト"],
    "Microsoft Teams": ["マイクロソフトチームズ"],
    "Notion": ["ノーション"],
    "Obsidian": ["オブシディアン"],
    "Slack": ["スラック"],
    "Spotify": ["スポティファイ"],
    "Windows": ["ウィンドウズ", "ウインドウズ"],
    "YouTube": ["ユーチューブ"],
  ]

  /// 後ろに続く版の数字の読みも変える名前（クロードオーパスファイブ → Claude Opus 5）。
  /// 数字の読みは普通の語にもなるため（ワン・ナイン）、版を付けて呼ぶ名前だけにする
  static let versionedNames: Set<String> = ["Claude Haiku", "Claude Opus", "Claude Sonnet"]

  /// 版の数字の読み
  static let digits: [(reading: String, digit: String)] = [
    ("ワン", "1"), ("ツー", "2"), ("スリー", "3"), ("フォー", "4"), ("ファイブ", "5"), ("シックス", "6"),
    ("セブン", "7"), ("エイト", "8"), ("ナイン", "9"),
  ]

  /// 版の読みと表記。1桁（ファイブ → 5）と小数（ファイブポイントファイブ・ファイブテンファイブ → 5.5）
  private static let versions: [(reading: String, version: String)] =
    digits.map { ($0.reading, $0.digit) }
    + digits.flatMap { major in
      digits.flatMap { minor in
        ["ポイント", "テン"].map { point in
          (major.reading + point + minor.reading, "\(major.digit).\(minor.digit)")
        }
      }
    }

  /// 読みと表記。長い読みから順に並べる（最長一致で分解するため）
  private static let entries = sorted(
    readings.flatMap { name, readings in
      readings.flatMap { reading in
        let plain = Entry(
          reading: Array(reading), name: name, baseReading: reading, baseName: name,
          isAmbiguous: false)
        guard versionedNames.contains(name) else { return [plain] }
        return [plain]
          + versions.map {
            Entry(
              reading: Array(reading + $0.reading), name: "\(name) \($0.version)",
              baseReading: reading, baseName: name, isAmbiguous: false)
          }
      }
    })
  /// 普通の語にもなる名前（`AmbiguousProductName`）を足したもの
  private static let entriesWithAmbiguous = sorted(
    entries
      + AmbiguousProductName.builtIn.map {
        Entry(
          reading: Array($0.reading), name: $0.name, baseReading: $0.reading, baseName: $0.name,
          isAmbiguous: true)
      })

  struct Entry: Sendable {
    let reading: [Character]
    let name: String
    /// 版の数字を除いた読みと表記
    let baseReading: String
    let baseName: String
    let isAmbiguous: Bool
  }

  private static func sorted(_ entries: [Entry]) -> [Entry] {
    entries.sorted { $0.reading.count > $1.reading.count }
  }

  /// カタカナの並び全体を製品名に分解した、名前の並び。分解できなければ `nil`。
  ///
  /// 普通の語にもなる名前を使わない分解を優先する。
  /// - Parameter dictionary: 利用者の辞書語の読み（カタカナ）と表記。同じ読みに違う表記の語があれば、その読みを使わない
  static func names(
    in characters: [Character], dictionary: [String: Set<String>] = [:]
  ) -> [Entry]? {
    guard
      let names = decompose(characters, with: entries, dictionary: dictionary)
        ?? decompose(characters, with: entriesWithAmbiguous, dictionary: dictionary)
    else { return nil }
    // 名前の並び全体と同じ読みの辞書語も、表記が違えば優先する
    let name = names.map(\.name).joined(separator: " ")
    return dictionary[String(characters), default: [name]] == [name] ? names : nil
  }

  /// 各位置で長い読みから試し、残りを分解できなければ短い読みに戻る。
  private static func decompose(
    _ characters: [Character], with entries: [Entry], dictionary: [String: Set<String>]
  ) -> [Entry]? {
    guard !characters.isEmpty else { return nil }
    // 位置ごとに、そこから先を分解できないと分かった印
    var failed = [Bool](repeating: false, count: characters.count)

    func decompose(from position: Int) -> [Entry]? {
      if position == characters.count { return [] }
      if failed[position] { return nil }
      for entry in entries {
        let end = position + entry.reading.count
        guard end <= characters.count, characters[position..<end].elementsEqual(entry.reading),
          dictionary[entry.baseReading, default: [entry.baseName]] == [entry.baseName],
          dictionary[String(entry.reading), default: [entry.name]] == [entry.name]
        else { continue }
        if let rest = decompose(from: end) {
          return [entry] + rest
        }
      }
      failed[position] = true
      return nil
    }
    return decompose(from: 0)
  }
}
