import Foundation

/// 翻訳の文体（TRN-14「文体を調整」）。選ぶと、訳し方の指示として翻訳の送信に添える。
///
/// 組み込みの文体と、利用者が足した文体（独自のスタイル）がある。どちらも非表示にできる。
/// 指示は利用者が選んだ・書いた文のため、文字列表現・リフレクションでは名前・指示を出さない（TRN-11）
public struct TranslationWritingStyle: Codable, Hashable, Sendable, Identifiable {
  /// 名前の文字数の上限
  public static let maxNameCharacters = 20
  /// 指示の文字数の上限（翻訳の送信経路の上限と同じ値）
  public static let maxInstructionCharacters = 300
  /// 足せる独自のスタイルの数の上限
  public static let maxCustomStyles = 30

  /// 識別子。組み込みは `builtin.` で始まり、独自のスタイルは UUID
  public let id: String
  public var name: String
  /// 訳し方の指示
  public var instruction: String
  /// 訳す先が日本語のときだけ使えるか（関西弁・ひらがななど）
  public var japaneseOnly: Bool
  /// 一覧の点の色（`TranslationWritingStyleColor`）
  public var color: TranslationWritingStyleColor

  public init(
    id: String = UUID().uuidString, name: String, instruction: String, japaneseOnly: Bool = false,
    color: TranslationWritingStyleColor = .gray
  ) {
    self.id = id
    self.name = name
    self.instruction = instruction
    self.japaneseOnly = japaneseOnly
    self.color = color
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, instruction, japaneseOnly, color
  }

  /// 色・日本語だけかが読めなくても（新しい版で足した色を古い版で読んだなど）、利用者が書いた名前と指示は捨てない
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try container.decode(String.self, forKey: .id),
      name: try container.decode(String.self, forKey: .name),
      instruction: try container.decode(String.self, forKey: .instruction),
      japaneseOnly: ((try? container.decodeIfPresent(Bool.self, forKey: .japaneseOnly)) ?? nil)
        ?? false,
      color: ((try? container.decodeIfPresent(
        TranslationWritingStyleColor.self, forKey: .color)) ?? nil) ?? .gray)
  }

  /// 組み込みの文体か
  public var isBuiltIn: Bool { id.hasPrefix("builtin.") }

  /// 名前・指示が空でなく、上限に収まるか
  public var isUsable: Bool {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    return !name.isEmpty && name.count <= Self.maxNameCharacters && !instruction.isEmpty
      && instruction.count <= Self.maxInstructionCharacters
  }

  /// 組み込みの文体（一覧の順）
  public static let builtIns: [TranslationWritingStyle] = [
    builtIn("polite", "丁寧", "ビジネスにふさわしい丁寧なトーンで書いてください。", .yellow),
    builtIn("casual", "カジュアル", "友達と話すみたいなカジュアルなトーンで全体を書いて。", .orange),
    builtIn("friendChat", "友達とチャット", "親しい友人同士とのチャットのように、くだけた口調で書いて。スラングを使ってもOK。", .white),
    builtIn(
      "genZ", "Z世代", "Z世代っぽく。略語やスラングを自然に使い、軽くて、くだけた感じに。句読点やピリオドは省略、英語は小文字中心で。", .blue),
    builtIn("forum", "ネットスレ", "Redditのようなネット掲示板での会話らしい文体で書いて。軽い皮肉やユーモアを交えてもOK。", .lightBlue),
    builtIn("workMail", "仕事メール", "仕事のメールにふさわしい、簡潔で礼儀正しい文章にしてください。", .slate),
    builtIn("support", "顧客対応", "顧客への返信として、丁寧で親身な言い回しで書いてください。", .slate),
    builtIn("form", "書類の記入", "書類やフォームに記入する文として、簡潔で正確に書いてください。", .tan),
    builtIn("post", "SNSつぶやき", "SNSに投稿するつぶやきとして、短く自然な文にしてください。", .yellow),
    builtIn("uiLabel", "UIラベル", "ボタンラベルやメニュー項目など、UIに最適なテキストにしてください。", .gray),
    builtIn("catchy", "キャッチー", "目を引くキャッチーな文章にしてください。", .orange),
    builtIn("promo", "SNS宣伝", "SNSでシェアされることを意識した、読者を引き込むような文章にしてください。", .orange),
    builtIn("paper", "論文", "学術論文のような文体で書いてください。正確で客観的、フォーマルにし、分野に合った専門用語を適切に使ってください。", .tan),
    builtIn("bullets", "箇条書き", "翻訳結果は文章ではなく、整理された箇条書きで出力してください。", .gray),
    builtIn("kansai", "関西弁", "自然な関西弁、特に大阪弁寄りの言い回しで書いてください。", .red, japaneseOnly: true),
    builtIn("hiragana", "ひらがな", "翻訳結果は、日本語初心者でも読めるようにひらがなと数字のみで書いてください。", .red, japaneseOnly: true),
  ]

  /// 既定で非表示にする組み込みの文体
  public static let defaultHiddenIDs = [
    "builtin.catchy", "builtin.promo", "builtin.bullets", "builtin.kansai", "builtin.hiragana",
  ]

  private static func builtIn(
    _ key: String, _ name: String, _ instruction: String, _ color: TranslationWritingStyleColor,
    japaneseOnly: Bool = false
  ) -> TranslationWritingStyle {
    TranslationWritingStyle(
      id: "builtin.\(key)", name: name, instruction: instruction, japaneseOnly: japaneseOnly,
      color: color)
  }

  /// 前後の空白を除いた値にする
  public func trimmed() -> TranslationWritingStyle {
    var style = self
    style.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    style.instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    return style
  }
}

extension TranslationWritingStyle: CustomStringConvertible, CustomReflectable {
  /// 名前・指示は出さない（TRN-11）
  public var description: String {
    "TranslationWritingStyle(id: \(isBuiltIn ? id : "custom"), japaneseOnly: \(japaneseOnly))"
  }

  public var customMirror: Mirror {
    Mirror(
      self, children: ["builtIn": isBuiltIn, "japaneseOnly": japaneseOnly], displayStyle: .struct)
  }
}

/// 文体の一覧の点の色
public enum TranslationWritingStyleColor: String, Codable, Hashable, Sendable, CaseIterable {
  case yellow, orange, white, blue, lightBlue, slate, tan, gray, red, green, purple
}

/// 文体を調整（TRN-14）の保存する状態。`TranslationPreferences.writingStyles` に持つ
public struct TranslationWritingStyleSettings: Codable, Hashable, Sendable {
  /// 「文体を調整」をオンにしているか。既定はオフ
  public var isEnabled: Bool
  /// 選んでいる文体の識別子。選んでいなければ `nil`
  public var selectedID: String?
  /// 非表示にした文体の識別子（組み込み・独自のスタイルとも）
  public var hiddenIDs: [String]
  /// 利用者が足した文体（足した順）
  public var customStyles: [TranslationWritingStyle]

  public init(
    isEnabled: Bool = false, selectedID: String? = nil,
    hiddenIDs: [String] = TranslationWritingStyle.defaultHiddenIDs,
    customStyles: [TranslationWritingStyle] = []
  ) {
    self.customStyles = Array(
      customStyles.filter { !$0.isBuiltIn && $0.isUsable }.map { $0.trimmed() }
        .reduce(into: [TranslationWritingStyle]()) { result, style in
          if !result.contains(where: { $0.id == style.id }) { result.append(style) }
        }
        .prefix(TranslationWritingStyle.maxCustomStyles))
    let known = Set(TranslationWritingStyle.builtIns.map(\.id) + self.customStyles.map(\.id))
    self.hiddenIDs = Array(Set(hiddenIDs.filter(known.contains))).sorted()
    self.isEnabled = isEnabled
    // 消した・知らない文体・非表示の文体は選ばない
    self.selectedID = selectedID.flatMap {
      known.contains($0) && !self.hiddenIDs.contains($0) ? $0 : nil
    }
  }

  /// 組み込みと独自のスタイルを合わせた一覧（組み込みが先）
  public var allStyles: [TranslationWritingStyle] {
    TranslationWritingStyle.builtIns + customStyles
  }

  /// 入力画面に並べる文体（非表示を除く）
  public var visibleStyles: [TranslationWritingStyle] {
    allStyles.filter { !hiddenIDs.contains($0.id) }
  }

  /// 選んでいる文体。「文体を調整」がオフなら `nil`
  public var selectedStyle: TranslationWritingStyle? {
    guard isEnabled, let selectedID else { return nil }
    return visibleStyles.first { $0.id == selectedID }
  }

  public func isHidden(_ id: String) -> Bool { hiddenIDs.contains(id) }

  /// 非表示にする・解除する。非表示にした文体は選ばない
  public mutating func setHidden(_ hidden: Bool, id: String) {
    self = TranslationWritingStyleSettings(
      isEnabled: isEnabled, selectedID: hidden && selectedID == id ? nil : selectedID,
      hiddenIDs: hidden ? hiddenIDs + [id] : hiddenIDs.filter { $0 != id },
      customStyles: customStyles)
  }

  /// 独自のスタイルを足す・直す（同じ識別子なら置き換える）。足せない（空・上限を超える・数の上限）なら `false`
  @discardableResult
  public mutating func save(_ style: TranslationWritingStyle) -> Bool {
    let style = style.trimmed()
    guard !style.isBuiltIn, style.isUsable else { return false }
    var styles = customStyles
    if let index = styles.firstIndex(where: { $0.id == style.id }) {
      styles[index] = style
    } else {
      guard styles.count < TranslationWritingStyle.maxCustomStyles else { return false }
      styles.append(style)
    }
    self = TranslationWritingStyleSettings(
      isEnabled: isEnabled, selectedID: selectedID, hiddenIDs: hiddenIDs, customStyles: styles)
    return true
  }

  /// 独自のスタイルを消す。組み込みは消さない（非表示にする）
  public mutating func delete(id: String) {
    self = TranslationWritingStyleSettings(
      isEnabled: isEnabled, selectedID: selectedID == id ? nil : selectedID,
      hiddenIDs: hiddenIDs, customStyles: customStyles.filter { $0.id != id })
  }

  private enum CodingKeys: String, CodingKey {
    case isEnabled, selectedID, hiddenIDs, customStyles
  }

  /// 失敗しない。読めない項目は既定値にし、読めない独自のスタイルは1つずつ捨てる
  public init(from decoder: any Decoder) throws {
    let defaults = TranslationWritingStyleSettings()
    guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
      self = defaults
      return
    }
    let styles =
      (try? container.decodeIfPresent([LossyStyle].self, forKey: .customStyles))??
      .compactMap(\.style) ?? []
    self.init(
      isEnabled: ((try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? nil)
        ?? defaults.isEnabled,
      selectedID: (try? container.decodeIfPresent(String.self, forKey: .selectedID)) ?? nil,
      hiddenIDs: ((try? container.decodeIfPresent([String].self, forKey: .hiddenIDs)) ?? nil)
        ?? defaults.hiddenIDs,
      customStyles: styles)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(isEnabled, forKey: .isEnabled)
    try container.encodeIfPresent(selectedID, forKey: .selectedID)
    try container.encode(hiddenIDs, forKey: .hiddenIDs)
    try container.encode(customStyles, forKey: .customStyles)
  }

  /// 読めない独自のスタイルを1つずつ捨てる
  private struct LossyStyle: Decodable {
    let style: TranslationWritingStyle?
    init(from decoder: any Decoder) throws {
      style = try? TranslationWritingStyle(from: decoder)
    }
  }
}

extension TranslationWritingStyleSettings: CustomStringConvertible, CustomReflectable {
  /// 独自のスタイルは件数だけを出す（TRN-11）
  public var description: String {
    "TranslationWritingStyleSettings(isEnabled: \(isEnabled), selected: \(selectedID == nil ? "nil" : "set"), "
      + "hidden: \(hiddenIDs.count), customStyles: \(customStyles.count))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "isEnabled": isEnabled, "selected": selectedID != nil, "hidden": hiddenIDs.count,
        "customStyles": customStyles.count,
      ], displayStyle: .struct)
  }
}
