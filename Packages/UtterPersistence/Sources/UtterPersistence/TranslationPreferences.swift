/// 翻訳（2.8節, #441）の設定。機能のオン・オフとショートカットは `AppSettings.translationEnabled`・`translationShortcut`。
///
/// 言語は BCP 47 の言語タグ（`ja`・`en`・`zh-Hans` など）、トーンは翻訳の識別子（`natural`・`polite`・`casual`・`literal`）で持つ。
/// 読めない項目は、項目ごとに既定値へ戻す（ほかの項目は捨てない）。
public struct TranslationPreferences: Codable, Hashable, Sendable {
  /// 表示できるトーンの識別子（表示する順）
  public static let allTones = ["natural", "polite", "casual", "literal"]

  /// 原文が日本語以外のときの訳す先。既定は日本語
  public var defaultTarget: String
  /// 原文が日本語のときの訳す先。既定は英語
  public var targetForJapanese: String
  /// 表示するトーン（`allTones` の中から、表示する順）。空にはしない
  public var tones: [String]
  /// 前面のアプリのスタイル区分を添えるか（CTX-01・03。送るのは区分だけ）。既定は添える
  public var usesAppStyle: Bool
  /// 置き換えた後にパネルを閉じるか。既定は閉じる
  public var closesAfterReplace: Bool
  /// 直前にパネルで選んだ訳す先。次回の初期値にする。選んでいなければ `nil`
  public var lastTarget: String?

  public init(
    defaultTarget: String = "ja", targetForJapanese: String = "en",
    tones: [String] = TranslationPreferences.allTones, usesAppStyle: Bool = true,
    closesAfterReplace: Bool = true, lastTarget: String? = nil
  ) {
    self.defaultTarget = defaultTarget
    self.targetForJapanese = targetForJapanese
    self.tones = Self.normalizedTones(tones)
    self.usesAppStyle = usesAppStyle
    self.closesAfterReplace = closesAfterReplace
    self.lastTarget = lastTarget
  }

  /// 知らない識別子と重複を除き、`allTones` の順に並べる。空になれば全部に戻す
  public static func normalizedTones(_ tones: [String]) -> [String] {
    let chosen = Set(tones)
    let result = allTones.filter(chosen.contains)
    return result.isEmpty ? allTones : result
  }

  private enum CodingKeys: String, CodingKey {
    case defaultTarget
    case targetForJapanese
    case tones
    case usesAppStyle
    case closesAfterReplace
    case lastTarget
  }

  /// 失敗しない。読めない項目は既定値にする
  public init(from decoder: any Decoder) throws {
    let defaults = TranslationPreferences()
    guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
      self = defaults
      return
    }
    func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
      (try? container.decodeIfPresent(type, forKey: key)) ?? nil
    }
    self.init(
      defaultTarget: Self.language(value(String.self, .defaultTarget)) ?? defaults.defaultTarget,
      targetForJapanese: Self.language(value(String.self, .targetForJapanese))
        ?? defaults.targetForJapanese,
      tones: value([String].self, .tones) ?? defaults.tones,
      usesAppStyle: value(Bool.self, .usesAppStyle) ?? defaults.usesAppStyle,
      closesAfterReplace: value(Bool.self, .closesAfterReplace) ?? defaults.closesAfterReplace,
      lastTarget: Self.language(value(String.self, .lastTarget)))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(defaultTarget, forKey: .defaultTarget)
    try container.encode(targetForJapanese, forKey: .targetForJapanese)
    try container.encode(tones, forKey: .tones)
    try container.encode(usesAppStyle, forKey: .usesAppStyle)
    try container.encode(closesAfterReplace, forKey: .closesAfterReplace)
    try container.encodeIfPresent(lastTarget, forKey: .lastTarget)
  }

  /// 空白だけ・空の言語タグは読めない値として扱う
  private static func language(_ value: String?) -> String? {
    guard let value, !value.allSatisfy(\.isWhitespace) else { return nil }
    return value
  }
}
