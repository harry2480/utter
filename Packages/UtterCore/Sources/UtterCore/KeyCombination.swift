/// ショートカットのキーの組み合わせ（REC-01, REC-02）。
///
/// 通常のキーと修飾キーの組み合わせか、修飾キー単独（右 Option 等）のどちらか。
/// 修飾キー単独を実際に割り当てられるかは `ShortcutCapabilities` で判定する。
public struct KeyCombination: Hashable, Sendable {
  /// 修飾キー以外のキー。修飾キー単独の組み合わせでは `nil`。
  public let key: ShortcutKey?
  public let modifiers: ShortcutModifiers
  /// 修飾キー単独のときの、左右のどちらのキーか（#390）。右 Option だけを割り当てて左 Option は文字入力に使う、
  /// といった使い分けのため。通常のキーの組み合わせと、左右のない Fn・左右を決めていない割当では `nil`
  public let side: ModifierSide?

  /// 通常のキーと修飾キーの組み合わせ。修飾キーなしも表せる。
  public init(key: ShortcutKey, modifiers: ShortcutModifiers = []) {
    self.key = key
    self.modifiers = modifiers
    side = nil
  }

  /// 修飾キー単独の組み合わせ。修飾キーが空なら `nil`。
  /// - Parameter side: 左右のどちらのキーか。左右を決めない・左右のない Fn なら `nil`。
  ///   左右のある修飾キー（Command・Option・Control・Shift）がちょうど1つのときだけ残し、それ以外では捨てる
  public init?(modifierOnly modifiers: ShortcutModifiers, side: ModifierSide? = nil) {
    guard !modifiers.isEmpty else { return nil }
    key = nil
    self.modifiers = modifiers
    self.side = Self.sidedModifiers.contains(modifiers) ? side : nil
  }

  /// 左右のある修飾キー。修飾キー単独でこのどれか1つのときだけ左右を持てる
  private static let sidedModifiers: [ShortcutModifiers] = [.command, .option, .control, .shift]

  public var isModifierOnly: Bool {
    key == nil
  }

  /// 修飾キーなしの Esc。セッション中のキャンセルに予約されている（REC-01）。
  public static let escape = KeyCombination(key: .escape)
}

// MARK: - Codable

/// 設定への保存用（REC-01, REC-02）。修飾キー単独を割り当てられるかは保存時に判定せず、
/// 利用時に `ShortcutValidator` と `ShortcutCapabilities` で判定する。
extension KeyCombination: Codable {
  enum CodingKeys: String, CodingKey {
    case key
    case modifiers
    case side
  }

  /// キーも修飾キーもない組み合わせは作れないため、読み込みを失敗させる。
  /// 左右は修飾キー単独のときだけ読み、読めない値は左右を決めていない割当（`nil`）にする（割当を推測で作らない）
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let modifiers = try container.decode(ShortcutModifiers.self, forKey: .modifiers)
    let side = try? container.decodeIfPresent(ModifierSide.self, forKey: .side)
    if let key = try container.decodeIfPresent(ShortcutKey.self, forKey: .key) {
      self.init(key: key, modifiers: modifiers)
    } else if let combination = KeyCombination(modifierOnly: modifiers, side: side) {
      self = combination
    } else {
      throw DecodingError.dataCorruptedError(
        forKey: .modifiers, in: container, debugDescription: "Empty key combination")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(key, forKey: .key)
    try container.encode(modifiers, forKey: .modifiers)
    try container.encodeIfPresent(side, forKey: .side)
  }
}

/// 修飾キーの左右（#390）。保存に使う名前（rawValue）は変えない
public enum ModifierSide: String, Codable, CaseIterable, Hashable, Sendable {
  case left
  case right
}
