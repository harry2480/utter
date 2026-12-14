/// 現在の環境で使えるショートカットの機能の範囲（REC-01, REC-02）。
///
/// 修飾キー単独（右 Option 等）の割当と、セッション中だけの Esc 捕捉はイベントタップと追加権限が必要なため、
/// 使う範囲を呼び出し側が明示する（イニシャライザには既定値を持たせない）。どちらも使わない範囲は `keyCombinationsOnly`。
/// 修飾キー単独は #51 の確認を受けて使う（#390）。Esc 捕捉は判定待ちで使わない（`modifierOnlyKeys`）
public struct ShortcutCapabilities: Hashable, Sendable {
  /// 修飾キー単独の割当を受け付けるか
  public let supportsModifierOnly: Bool
  /// セッション中だけ Esc を捕捉してキャンセルに使うか（REC-01）
  public let supportsEscapeCapture: Bool

  public init(supportsModifierOnly: Bool, supportsEscapeCapture: Bool) {
    self.supportsModifierOnly = supportsModifierOnly
    self.supportsEscapeCapture = supportsEscapeCapture
  }

  /// 通常のキー組み合わせだけを使い、イベントタップを作らない範囲（追加権限なし, PERM-01）
  public static let keyCombinationsOnly = ShortcutCapabilities(
    supportsModifierOnly: false, supportsEscapeCapture: false)

  /// 通常のキー組み合わせと修飾キー単独を使い、Esc 捕捉は使わない範囲（#390）。
  /// 修飾キー単独は、割り当てたときだけ入力監視のイベントタップを作る（通常の組み合わせだけの利用者に権限を増やさない, PERM-01）
  public static let modifierOnlyKeys = ShortcutCapabilities(
    supportsModifierOnly: true, supportsEscapeCapture: false)

  /// 通常のキー組み合わせ・修飾キー単独と、セッション中だけの Esc 捕捉を使う範囲（REC-01）。
  /// Esc の捕捉はショートカットを登録できたときだけアクセシビリティのイベントタップを作り、録音〜整形中だけ有効にする
  public static let modifierOnlyKeysAndEscape = ShortcutCapabilities(
    supportsModifierOnly: true, supportsEscapeCapture: true)
}
