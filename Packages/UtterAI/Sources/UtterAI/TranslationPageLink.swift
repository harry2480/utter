import Foundation

/// URL 翻訳（TRN-19）で読ませるリンク。選んだ・打った文がリンク1つだけのときに作れる。
///
/// `https://` のない書き方（`example.com/a`・`www.example.com`）もリンクにし、`https://` を付けて送る。
/// ただしファイル名・コードの書き方（`README.md`・`Node.js`）と取り違えないよう、`www.` で始まるか、
/// よく使われるトップレベルドメイン（`schemelessTopLevelDomains`）で終わる名前だけにする。
///
/// Claude が自分の側でページを読みに行くため、この Mac からページへは接続しない。
/// 社内の住所（localhost・プライベートアドレス・`.local`・ドットのない名前）と、利用者名・パスワードを含むリンクは
/// 送らない（社内のページの URL や認証情報を外へ出さない）
public struct TranslationPageLink: Hashable, Sendable {
  /// 送るリンク（前後の空白を除き、`https://` のない書き方なら `https://` を付けたもの）
  public let url: String

  /// Claude の web fetch が読める URL の長さの上限
  public static let maxLength = 250

  /// リンク1つだけの文ならリンクにする。そうでなければ `nil`（ふつうの翻訳にする）
  public init?(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
    // 先頭が「スキーム://」のときだけ書いてあるとみなす（クエリの中の別の URL では判定しない）
    let hasScheme =
      trimmed.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*://"#, options: .regularExpression) != nil
    let candidate = hasScheme ? trimmed : "https://" + trimmed
    guard let components = URLComponents(string: candidate),
      // 上限は Claude の側で数える、日本語などを % で表した後の長さで確かめる
      let encoded = components.string, encoded.count <= Self.maxLength,
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      components.user == nil, components.password == nil,
      let host = components.host?.lowercased(), Self.isPublicHost(host),
      // `https://` のない書き方は ASCII の名前だけ（空白のない日本語の文の「…は example.com」を取り違えない）
      hasScheme
        || (host.allSatisfy(\.isASCII)
          && Self.looksLikeSchemelessHost(host, hasPath: !components.path.isEmpty))
    else { return nil }
    url = candidate
  }

  /// `https://` のない書き方をリンクとみなす名前か。`www.` で始まるか、よく使われるトップレベルドメインで終わるか、
  /// パスが続く（ファイルの拡張子でない）名前
  static func looksLikeSchemelessHost(_ host: String, hasPath: Bool = false) -> Bool {
    let host = host.hasSuffix(".") ? String(host.dropLast()) : host
    if host.hasPrefix("www."), host.split(separator: ".").count >= 3 { return true }
    guard let last = host.split(separator: ".").last.map(String.init) else { return false }
    if schemelessTopLevelDomains.contains(last) { return true }
    // パスが続けば、知らないトップレベルドメインでもリンクとみなす（ファイルの拡張子は除く）
    return hasPath && last.count >= 2 && last.allSatisfy { $0.isASCII && $0.isLetter }
      && !fileExtensions.contains(last)
  }

  /// パスが続いてもリンクとみなさない、ファイルの拡張子・コードの書き方
  static let fileExtensions: Set<String> = [
    "md", "markdown", "txt", "js", "mjs", "cjs", "ts", "tsx", "jsx", "json", "yml", "yaml", "toml",
    "xml", "html", "htm", "css", "scss", "swift", "m", "h", "c", "cc", "cpp", "hpp", "rs", "go",
    "py", "rb", "php", "java", "kt", "kts", "sh", "zsh", "bash", "lock", "log", "csv", "pdf", "png",
    "jpg", "jpeg", "gif", "svg", "webp", "zip", "gz", "tar", "dmg", "pkg", "exe", "dll", "so",
    "plist", "xcconfig", "pbxproj", "storyboard", "xib", "env", "ini", "cfg", "conf", "sql", "db",
    "vue", "svelte", "dart", "lua", "pl", "r", "scala", "ex", "exs", "erl", "hs", "ml", "fs",
    "config", "resolved", "app", "ai",
  ]

  /// `https://` のない書き方でリンクとみなすトップレベルドメイン。
  /// ファイルの拡張子・コード・アプリ名と重なるもの（md・js・sh・go・rs・py・me・in・so・app・ai など）は入れない
  static let schemelessTopLevelDomains: Set<String> = [
    "com", "net", "org", "edu", "gov", "io", "dev", "co", "jp", "info", "biz",
    "xyz", "tech", "news", "blog", "page", "site", "cloud", "tv", "gg", "us", "uk", "de", "fr",
    "cn", "kr", "tw", "ca", "au", "eu", "nz",
  ]

  /// 外から読める名前か。社内の住所は `false`
  static func isPublicHost(_ host: String) -> Bool {
    let host = host.hasSuffix(".") ? String(host.dropLast()) : host
    // 空の区切りがある名前（localhost.. など）は送らない
    guard !host.isEmpty, !host.split(separator: ".", omittingEmptySubsequences: false).contains("")
    else { return false }
    // IPv6 の住所（[::1] など）は送らない
    if host.contains(":") { return false }
    if let octets = ipv4Octets(host) { return isPublicIPv4(octets) }
    // 数字とドットだけで IPv4 として読めない名前（10.1 など）は、住所の略記のことがあるため送らない
    if host.allSatisfy({ $0.isNumber || $0 == "." }) { return false }
    // 16進・8進の表記の住所（0x7f.0.0.1 など）も送らない
    if host.split(separator: ".").contains(where: { $0.hasPrefix("0x") }) { return false }
    guard host.contains(".") else { return false }
    let privateSuffixes = [
      ".local", ".localdomain", ".localhost", ".internal", ".intranet", ".lan", ".home",
      ".home.arpa", ".corp",
      ".test", ".ts.net",
    ]
    // 名前そのもの（home.arpa など）と、その下の名前の両方を送らない
    return host != "localhost"
      && !privateSuffixes.contains { host.hasSuffix($0) || host == String($0.dropFirst()) }
  }

  private static func ipv4Octets(_ host: String) -> [Int]? {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    let octets = parts.compactMap { part -> Int? in
      // 先頭が 0 の区切り（8進の表記）は IPv4 として読まない（呼び出し元で送らない側に倒す）
      guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber),
        part == "0" || !part.hasPrefix("0")
      else { return nil }
      return Int(part).flatMap { $0 <= 255 ? $0 : nil }
    }
    return octets.count == 4 ? octets : nil
  }

  private static func isPublicIPv4(_ octets: [Int]) -> Bool {
    switch (octets[0], octets[1]) {
    case (0, _), (10, _), (127, _), (169, 254), (192, 168): false
    case (172, 16...31), (100, 64...127), (198, 18...19): false
    case (224...255, _): false
    default: true
    }
  }
}

// リンクはログに出さない（TRN-11）
extension TranslationPageLink: CustomStringConvertible, CustomReflectable {
  public var description: String { "TranslationPageLink(length: \(url.count))" }

  public var customMirror: Mirror { Mirror(self, children: ["length": url.count]) }
}

/// URL 翻訳（TRN-19）の上限
public enum TranslationPageLimits {
  /// 読んだページの本文の上限（トークン）。超える分は Claude の側で切り捨てる
  public static let maxContentTokens = 30_000
  /// 応答（ページ本文の全文訳）の上限のトークン数。超えたら、届いた分を途中までの訳として出す
  public static let maxOutputTokens = 32_000
  /// 応答の上限に達して途中で切れた訳に添える注記
  public static let truncatedNote = "長いページのため、途中までの訳です。"
  /// 区切りの行を一度も書かずに返した応答（全文訳を断った・聞き返したなど）に添える注記。
  /// この注記の付いた結果は、ページの訳ではなく Claude からの返事として出す
  public static let replyNote = "Claude はページを訳さず、この返事を返しました。"
  /// 続きを訳すときに送る、前回までの訳の終わりの部分の文字数
  public static let continuationAnchorCharacters = 800
  /// ページの本文が長く、読める上限までしか読めなかったときに添える注記
  public static let contentLimitedNote = "ページの本文が長いため、後ろの部分は読めていない見込みです。"

  /// ページを読ませる送信で、入力に足して見込むトークン数（道具の説明・道具の呼び出しの分）。
  /// 少なめに見積もらないよう多めにする（AI-05）
  public static let toolInputAllowance = 3_000
}
