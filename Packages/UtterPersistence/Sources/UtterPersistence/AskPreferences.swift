import Foundation

/// 気軽に聞く（2.9節, #446）の設定。機能のオン・オフとショートカットは `AppSettings.askEnabled`・`askShortcut`、
/// 履歴は `askHistoryEnabled`・`askHistoryRetention`。
///
/// 読めない項目は、項目ごとに既定値へ戻す（ほかの項目は捨てない）。
public struct AskPreferences: Codable, Hashable, Sendable {
  /// 質問に使う Claude のモデル名。`nil` なら整形用モデル名（`AppSettings.refinementModel`）を使う
  public var model: String?
  /// 前面のアプリのスタイル区分を添えるか（CTX-01・03。送るのは区分だけ）。既定は添える
  public var usesAppStyle: Bool
  /// パネルを開いたときに、前面のアプリの選択テキストを自動で添えるか（ASK-03）。既定は添えない
  public var attachesSelectionAutomatically: Bool

  public init(
    model: String? = nil, usesAppStyle: Bool = true, attachesSelectionAutomatically: Bool = false
  ) {
    self.model = Self.model(model)
    self.usesAppStyle = usesAppStyle
    self.attachesSelectionAutomatically = attachesSelectionAutomatically
  }

  /// 実際に使うモデル名。設定していなければ整形用モデル名
  public func resolvedModel(refinementModel: String) -> String {
    model ?? refinementModel
  }

  private enum CodingKeys: String, CodingKey {
    case model
    case usesAppStyle
    case attachesSelectionAutomatically
  }

  /// 失敗しない。読めない項目は既定値にする
  public init(from decoder: any Decoder) throws {
    let defaults = AskPreferences()
    guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
      self = defaults
      return
    }
    func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
      (try? container.decodeIfPresent(type, forKey: key)) ?? nil
    }
    self.init(
      model: value(String.self, .model),
      usesAppStyle: value(Bool.self, .usesAppStyle) ?? defaults.usesAppStyle,
      attachesSelectionAutomatically: value(Bool.self, .attachesSelectionAutomatically)
        ?? defaults.attachesSelectionAutomatically)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(model, forKey: .model)
    try container.encode(usesAppStyle, forKey: .usesAppStyle)
    try container.encode(attachesSelectionAutomatically, forKey: .attachesSelectionAutomatically)
  }

  /// 前後の空白を除く。空なら `nil`（整形用モデル名を使う）
  private static func model(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    return trimmed
  }
}
