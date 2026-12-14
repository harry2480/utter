import UtterCore

/// Fn（地球儀キー）とほかのキーの組み合わせ（Fn＋J 等）を、イベントタップで受けるための登録内容（REC-02, #469）。
///
/// RegisterEventHotKey は Fn を修飾キーとして扱えないため、Fn を含む機能のショートカット（Edit Mode・翻訳・気軽に聞く）は
/// アクセシビリティのイベントタップで押下を受けて止める（`FunctionChordRegistrar`）。録音ショートカットには使わない（録音は Fn 単独）。
///
/// 受け付けるのは文字キー・数字キーだけ。F キー・矢印キーは Fn の層にあるキーで、押下に Fn のビットが付くため Fn の有無を区別できず、
/// Space・Return・Tab・Delete・Esc・英数・かなは普段の入力・操作に使うため扱わない。
/// macOS が地球儀キーで使う組み合わせ（`systemGlobeChords`）も扱わない。
struct FunctionChordSpec: Hashable, Sendable {
  /// 仮想キーコード
  let keyCode: Int
  /// 押されているべき修飾キー（Fn を含む）。過不足なく一致したときだけ受ける
  let modifiers: ShortcutModifiers

  /// Fn を含む組み合わせを登録内容にする。Fn を含まない組み合わせは RegisterEventHotKey で登録する（`CarbonHotKeySpec`）
  static func make(for combination: KeyCombination) -> Result<FunctionChordSpec, HotKeySpecIssue> {
    guard let key = combination.key else { return .failure(.modifierOnly) }
    // 呼び出し側は Fn を含むときだけ呼ぶ（含まなければ前提違反）
    guard combination.modifiers.contains(.function) else { return .failure(.unsupportedKey) }
    guard isChordKey(key), let keyCode = MacKeyCodes.keyCode(for: key) else {
      return .failure(.unsupportedFunctionChordKey)
    }
    if isSystemGlobeChord(combination) {
      return .failure(.systemGlobeChord)
    }
    return .success(FunctionChordSpec(keyCode: Int(keyCode), modifiers: combination.modifiers))
  }

  /// Fn と組み合わせられるキー（英字・数字）
  static func isChordKey(_ key: ShortcutKey) -> Bool {
    let name = key.rawValue
    guard name.count == 1, let character = name.first else { return false }
    return character.isASCII && (character.isLetter || character.isNumber)
  }

  /// macOS が地球儀キーで使う組み合わせか。
  ///
  /// Apple の一覧（https://support.apple.com/en-us/102650 、2026-09-14 公開の版）にある Fn＋文字キーの組み合わせ。
  /// システムのショートカットの一覧（`SystemShortcuts`）に出ないもの（Fn＋E の絵文字など）があるため、ここで固定で断る。
  /// 一覧に出るものは、登録時と記録時にシステムのショートカットとの競合としても検出する
  static func isSystemGlobeChord(_ combination: KeyCombination) -> Bool {
    systemGlobeChords.contains(combination)
  }

  /// Fn＋A（Dock）・C（コントロールセンター）・D（音声入力）・E（絵文字）・F（フルスクリーン）・H（デスクトップ）・
  /// N（通知センター）・Q（クイックメモ）・Shift＋Fn＋A（アプリ）
  static let systemGlobeChords: Set<KeyCombination> = {
    var result: Set<KeyCombination> = []
    for name in ["a", "c", "d", "e", "f", "h", "n", "q"] {
      if let key = ShortcutKey(rawValue: name) {
        result.insert(KeyCombination(key: key, modifiers: .function))
      }
    }
    if let key = ShortcutKey(rawValue: "a") {
      result.insert(KeyCombination(key: key, modifiers: [.function, .shift]))
    }
    return result
  }()
}
