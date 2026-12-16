/// 翻訳（2.8節, #441）の設定。機能のオン・オフとショートカットは `AppSettings.translationEnabled`・`translationShortcut`。
///
/// 言語は BCP 47 の言語タグ（`ja`・`en`・`zh-Hans` など）、トーンは翻訳の識別子（`natural`・`polite`・`casual`・`literal`）で持つ。
/// 読めない項目は、項目ごとに既定値へ戻す（ほかの項目は捨てない）。
/// 直近の状況（`recentSituations`）は利用者が打った文のため、文字列表現・リフレクションでは件数だけを出す（TRN-11）。
public struct TranslationPreferences: Codable, Hashable, Sendable {
  /// 表示できるトーンの識別子（表示する順）
  public static let allTones = ["natural", "polite", "casual", "literal"]
  /// 覚えておく直近の状況の件数（TRN-06）
  public static let maxRecentSituations = 5
  /// 状況の文字数の上限（TRN-09。翻訳の送信経路の上限と同じ値）
  public static let maxSituationCharacters = 200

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
  /// パネルの「@」で直近に使った状況（相手・場面など, TRN-06）。新しい順に `maxRecentSituations` 件まで。
  /// 機密・除外アプリで始めた翻訳では足さない（呼び出し側が判定する）。設定から消せる
  public var recentSituations: [String]
  /// 訳した原文・訳案を、この Mac の中だけに履歴として残すか（TRN-12）。既定は残さない（オプトイン）。機密・除外アプリで始めた翻訳は残さない
  public var historyEnabled: Bool
  /// 翻訳の履歴を残す期間（TRN-12）。既定は7日。選択肢は質問の履歴と同じ
  public var historyRetention: AskHistoryRetention
  /// 訳案と同じ1回の応答で、キーフレーズ（語ごとの意味・例文・類語, TRN-15）も求めて出すか。既定は出す。
  /// オフなら求めない（応答が短くなり、費用が減る）
  public var showsKeyPhrases: Bool
  /// 翻訳ウィンドウのキーフレーズのカードを開いているか（TRN-15）。最後に開閉した状態を覚える。既定は開く
  public var keyPhrasesExpanded: Bool

  public init(
    defaultTarget: String = "ja", targetForJapanese: String = "en",
    tones: [String] = TranslationPreferences.allTones, usesAppStyle: Bool = true,
    closesAfterReplace: Bool = true, lastTarget: String? = nil, recentSituations: [String] = [],
    historyEnabled: Bool = false, historyRetention: AskHistoryRetention = .default,
    showsKeyPhrases: Bool = true, keyPhrasesExpanded: Bool = true
  ) {
    self.defaultTarget = defaultTarget
    self.targetForJapanese = targetForJapanese
    self.tones = Self.normalizedTones(tones)
    self.usesAppStyle = usesAppStyle
    self.closesAfterReplace = closesAfterReplace
    self.lastTarget = lastTarget
    self.recentSituations = Self.normalizedSituations(recentSituations)
    self.historyEnabled = historyEnabled
    self.historyRetention = historyRetention
    self.showsKeyPhrases = showsKeyPhrases
    self.keyPhrasesExpanded = keyPhrasesExpanded
  }

  /// 状況を直近の先頭に足す。前後の空白を除き、空・上限を超える文は足さない。同じ文は先頭へ移す。足したら `true`
  @discardableResult
  public mutating func rememberSituation(_ situation: String) -> Bool {
    let trimmed = situation.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isUsableSituation(trimmed) else { return false }
    let updated = Self.normalizedSituations([trimmed] + recentSituations)
    guard updated != recentSituations else { return false }
    recentSituations = updated
    return true
  }

  /// 前後の空白を除き、空・上限を超える文と重複を除いて、先頭から `maxRecentSituations` 件にする
  public static func normalizedSituations(_ situations: [String]) -> [String] {
    var seen: Set<String> = []
    return Array(
      situations
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { isUsableSituation($0) && seen.insert($0).inserted }
        .prefix(maxRecentSituations))
  }

  private static func isUsableSituation(_ situation: String) -> Bool {
    !situation.isEmpty && situation.count <= maxSituationCharacters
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
    case recentSituations
    case historyEnabled
    case historyRetention
    case showsKeyPhrases
    case keyPhrasesExpanded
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
      lastTarget: Self.language(value(String.self, .lastTarget)),
      recentSituations: value([String].self, .recentSituations) ?? [],
      historyEnabled: value(Bool.self, .historyEnabled) ?? defaults.historyEnabled,
      historyRetention: value(AskHistoryRetention.self, .historyRetention)
        ?? defaults.historyRetention,
      showsKeyPhrases: value(Bool.self, .showsKeyPhrases) ?? defaults.showsKeyPhrases,
      keyPhrasesExpanded: value(Bool.self, .keyPhrasesExpanded) ?? defaults.keyPhrasesExpanded)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(defaultTarget, forKey: .defaultTarget)
    try container.encode(targetForJapanese, forKey: .targetForJapanese)
    try container.encode(tones, forKey: .tones)
    try container.encode(usesAppStyle, forKey: .usesAppStyle)
    try container.encode(closesAfterReplace, forKey: .closesAfterReplace)
    try container.encodeIfPresent(lastTarget, forKey: .lastTarget)
    try container.encode(recentSituations, forKey: .recentSituations)
    try container.encode(historyEnabled, forKey: .historyEnabled)
    try container.encode(historyRetention, forKey: .historyRetention)
    try container.encode(showsKeyPhrases, forKey: .showsKeyPhrases)
    try container.encode(keyPhrasesExpanded, forKey: .keyPhrasesExpanded)
  }

  /// 空白だけ・空の言語タグは読めない値として扱う
  private static func language(_ value: String?) -> String? {
    guard let value, !value.allSatisfy(\.isWhitespace) else { return nil }
    return value
  }
}

extension TranslationPreferences: CustomStringConvertible, CustomReflectable {
  /// 直近の状況は件数だけを出す（利用者が打った文をログに出さない, TRN-11）
  public var description: String {
    "TranslationPreferences(defaultTarget: \(defaultTarget), targetForJapanese: \(targetForJapanese), "
      + "tones: \(tones), usesAppStyle: \(usesAppStyle), closesAfterReplace: \(closesAfterReplace), "
      + "lastTarget: \(lastTarget ?? "nil"), recentSituations: \(recentSituations.count), "
      + "historyEnabled: \(historyEnabled), historyRetention: \(historyRetention.rawValue), "
      + "showsKeyPhrases: \(showsKeyPhrases), keyPhrasesExpanded: \(keyPhrasesExpanded))"
  }

  public var customMirror: Mirror {
    Mirror(
      self,
      children: [
        "defaultTarget": defaultTarget, "targetForJapanese": targetForJapanese, "tones": tones,
        "usesAppStyle": usesAppStyle, "closesAfterReplace": closesAfterReplace,
        "lastTarget": lastTarget as Any, "recentSituations": recentSituations.count,
        "historyEnabled": historyEnabled, "historyRetention": historyRetention,
        "showsKeyPhrases": showsKeyPhrases, "keyPhrasesExpanded": keyPhrasesExpanded,
      ],
      displayStyle: .struct)
  }
}
