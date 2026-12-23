import AppKit
import Carbon.HIToolbox
import UtterCore

/// 設定画面で録音ショートカットを記録するときの、キー入力の解釈（REC-01, REC-02）。
///
/// 「記録」を押した後の次のキー入力を `KeyCombination` にする。受け付けるのは、RegisterEventHotKey で登録できる
/// 通常のキーの組み合わせ（`CarbonHotKeySpec`）と、録音ショートカットに限り修飾キー1つの単独（右 Option 等。左右を区別する, #390）。
/// Fn＋キー（Fn＋J 等）は、機能のショートカット（Edit Mode・翻訳・気軽に聞く）でだけ受け付ける（`acceptsFunctionChord`。
/// 英字・数字のキーだけで、macOS が地球儀キーで使う組み合わせは断る。`FunctionChordSpec`, #469）。
/// 録音ショートカットの Fn は単独で、録音の操作方式が Toggle のときだけ受け付ける。録音への Fn＋キー、Push-to-talk の Fn 単独は扱わない
/// （Push-to-talk は Fn の押下で録音を始めるため、Fn+← などの普段の操作でも始まる。システムのショートカットの一覧は
/// F キー・矢印キーの項目の Fn のビットを外して照合するため、重なりとしても検出できない）。
/// 修飾キーなしの Esc は記録の取り消しに使う。
///
/// OS のイベントは受け取らない純粋な値型で、画面（`NSEvent` のローカルモニター）が `Event` にして渡す。
/// 入力されたキーは結果の組み合わせ以外に保持せず、ログにも出さない。
struct ShortcutRecorder: Sendable {
  /// 画面から渡すキー入力
  enum Event: Hashable, Sendable {
    /// 修飾キー以外のキーの押下（`NSEvent.keyCode` と、そのとき押されている修飾キー）。キーリピートは渡さない
    case keyDown(keyCode: UInt16, modifiers: ShortcutModifiers)
    /// 修飾キーの押下・解放（変化したキーの `NSEvent.keyCode` と、変化した後に押されている修飾キー）
    case flagsChanged(keyCode: UInt16, modifiers: ShortcutModifiers)
  }

  /// キー入力の結果
  enum Outcome: Hashable, Sendable {
    /// 割り当てられる組み合わせ。記録を終える
    case recorded(KeyCombination)
    /// 修飾キーなしの Esc。割当を変えずに記録を終える
    case cancelled
    /// 割り当てられない。理由を示し、記録を続ける
    case rejected(ShortcutRecordingIssue)
  }

  /// 競合を検出する相手（有効なシステムのショートカット）。記録を始めるときに取得する
  let systemShortcuts: [ShortcutBinding]
  /// 修飾キー単独を受け付けるときの録音の操作方式（競合の判定に使う）。`nil` なら受け付けない（Edit Mode のショートカット）
  let modifierOnlyMode: ShortcutTriggerMode?
  /// Fn＋キーを受け付けるか（機能のショートカットだけ, #469）
  let acceptsFunctionChord: Bool
  /// 最後に通常のキーを押してから、同時に押された修飾キー。修飾キーだけを押して離したことの判定に使う
  private var pressedModifiers: ShortcutModifiers = []
  /// 最後に通常のキーを押してから押した修飾キーの物理キー（左右の区別）。修飾キー単独の記録に使う
  private var pressedKeys: Set<ModifierOnlyKey> = []
  /// 修飾キーを押したまま通常のキーを押した後（または記録を始めたときに修飾キーが押されていたとき）、
  /// すべての修飾キーが離れるのを待っているか。
  /// 待っている間の修飾キーの変化は単独の判定に使わない（残りの修飾キーを離したことを、単独で押して離したと取り違えない）
  private var awaitingAllReleased = false

  /// - Parameters:
  ///   - systemShortcuts: 競合を検出する相手（有効なシステムのショートカット）
  ///   - modifierOnlyMode: 修飾キー単独を受け付けるときの録音の操作方式。録音ショートカットなら設定中の操作方式を渡す。
  ///     Edit Mode のショートカットは修飾キー単独を扱わないため `nil`
  ///   - heldModifiers: 記録を始めたときに押されている修飾キー。押されていれば、すべて離すまで修飾キー単独として扱わない
  ///     （記録の前から押していたキーを離したことを、押して離したと取り違えない）
  ///   - acceptsFunctionChord: Fn＋キーを受け付けるか。機能のショートカット（Edit Mode・翻訳・気軽に聞く）だけ `true`
  init(
    systemShortcuts: [ShortcutBinding], modifierOnlyMode: ShortcutTriggerMode? = nil,
    heldModifiers: ShortcutModifiers = [], acceptsFunctionChord: Bool = false
  ) {
    self.systemShortcuts = systemShortcuts
    self.modifierOnlyMode = modifierOnlyMode
    self.acceptsFunctionChord = acceptsFunctionChord
    awaitingAllReleased = !heldModifiers.isEmpty
  }

  /// キー入力を1つ受け取る。結果がまだ決まらない（修飾キーを押している途中）なら `nil`。
  mutating func handle(_ event: Event) -> Outcome? {
    switch event {
    case .keyDown(let keyCode, let modifiers):
      pressedModifiers = []
      pressedKeys = []
      awaitingAllReleased = !modifiers.isEmpty
      if Int(keyCode) == kVK_Escape, modifiers.isEmpty {
        return .cancelled
      }
      let result = Self.combination(keyCode: keyCode, modifiers: modifiers)
      switch result {
      case .failure(let issue):
        return .rejected(issue)
      case .success(let combination):
        return outcome(for: combination)
      }
    case .flagsChanged(let keyCode, let modifiers):
      if awaitingAllReleased {
        // すべて離れたら、次の押下から受け付け直す
        awaitingAllReleased = !modifiers.isEmpty
        return nil
      }
      guard modifiers.isEmpty else {
        pressedModifiers.formUnion(modifiers)
        if let key = ModifierOnlyKey(keyCode: Int(keyCode)) {
          pressedKeys.insert(key)
        }
        return nil
      }
      // 通常のキーを挟まずにすべての修飾キーを離した
      let released = pressedModifiers
      let keys = pressedKeys
      pressedModifiers = []
      pressedKeys = []
      guard !released.isEmpty else { return nil }
      // Fn は単独（修飾キー単独を受け付けるとき）だけ。ほかの修飾キーと一緒なら対応しない
      if released.contains(.function), released != .function || modifierOnlyMode == nil {
        return .rejected(.functionModifier)
      }
      guard modifierOnlyMode != nil else { return .rejected(.modifierOnly) }
      // 修飾キー単独は1つだけ。左右を含めて押したキーを決められなければ受け付けない
      guard keys.count == 1, let key = keys.first, key.modifier == released else {
        return .rejected(.multipleModifiers)
      }
      return outcome(for: key.combination)
    }
  }

  /// 組み合わせを割り当てられれば記録を終え、割り当てられなければ理由を返す
  private func outcome(for combination: KeyCombination) -> Outcome {
    if let issue = Self.issue(
      for: combination, systemShortcuts: systemShortcuts, modifierOnlyMode: modifierOnlyMode,
      acceptsFunctionChord: acceptsFunctionChord)
    {
      return .rejected(issue)
    }
    return .recorded(combination)
  }

  // MARK: - 変換と判定

  /// 押されたキーを組み合わせにする。対応表（`MacKeyCodes`）にないキーは `unsupportedKey`。
  ///
  /// `NSEvent` は F キー・矢印キーの押下に Fn のビット（`.function`）を付けるため、これらのキーでは外す
  /// （`SystemShortcuts` の照合と同じ）。そのため Fn を押しながらの F キー・矢印キーは Fn なしと同じに扱う。
  static func combination(keyCode: UInt16, modifiers: ShortcutModifiers)
    -> Result<KeyCombination, ShortcutRecordingIssue>
  {
    guard let name = MacKeyCodes.namesByCode[UInt32(keyCode)], let key = ShortcutKey(rawValue: name)
    else { return .failure(.unsupportedKey) }
    var modifiers = modifiers
    if MacKeyCodes.isFunctionKey(key) || MacKeyCodes.isArrowKey(key) {
      modifiers.remove(.function)
    }
    return .success(KeyCombination(key: key, modifiers: modifiers))
  }

  /// 録音ショートカットとして割り当てられない理由。割り当てられるなら `nil`。
  ///
  /// 登録時（`GlobalShortcutController`）と同じく、RegisterEventHotKey で扱えるか（`CarbonHotKeySpec`）と、
  /// Esc の予約・システムのショートカットとの競合（`ShortcutValidator`）を確かめる。
  /// 修飾キー単独は `modifierOnlyMode` があるときだけ受け付け、その操作方式で実際に起きる競合だけを見る
  /// （Toggle は他のキーを挟まずに離したときだけ反応するため、その修飾キーを含むショートカットとの重なりを除く）。
  /// 他アプリが独自に処理するショートカットは検出できない。
  /// Fn＋キーは `acceptsFunctionChord` のときだけ、イベントタップで受けられるか（`FunctionChordSpec`）を確かめる。
  /// - Parameters:
  ///   - modifierOnlyMode: 修飾キー単独を受け付けるときの録音の操作方式。`nil` なら修飾キー単独を受け付けない
  ///   - acceptsFunctionChord: Fn＋キーを受け付けるか。機能のショートカットだけ `true`
  static func issue(
    for combination: KeyCombination, systemShortcuts: [ShortcutBinding],
    modifierOnlyMode: ShortcutTriggerMode? = nil, acceptsFunctionChord: Bool = false
  ) -> ShortcutRecordingIssue? {
    if combination.isModifierOnly {
      return modifierOnlyIssue(
        for: combination, systemShortcuts: systemShortcuts, mode: modifierOnlyMode)
    }
    if acceptsFunctionChord, combination.modifiers.contains(.function) {
      if case .failure(let issue) = FunctionChordSpec.make(for: combination) {
        return ShortcutRecordingIssue(issue)
      }
    } else if case .failure(let issue) = CarbonHotKeySpec.make(for: combination) {
      return ShortcutRecordingIssue(issue)
    }
    let issues = ShortcutValidator(capabilities: .keyCombinationsOnly).issues(
      for: combination, bindingID: GlobalShortcutController.recordBindingID,
      registered: systemShortcuts)
    return issues.first.map { ShortcutRecordingIssue($0) }
  }

  private static func modifierOnlyIssue(
    for combination: KeyCombination, systemShortcuts: [ShortcutBinding],
    mode: ShortcutTriggerMode?
  ) -> ShortcutRecordingIssue? {
    if combination.modifiers.contains(.function), combination.modifiers != .function || mode == nil
    {
      return .functionModifier
    }
    guard let mode else { return .modifierOnly }
    // 修飾キー1つで、左右を決めたもの（右 Option 等）か Fn だけ
    guard let key = ModifierOnlyKey(combination: combination) else { return .multipleModifiers }
    // Fn 単独は Toggle だけ（Push-to-talk では Fn+← などの普段の操作で録音が始まる）
    if key == .function, mode == .pushToTalk { return .functionPushToTalk }
    let issues = GlobalShortcutController.applicableIssues(
      ShortcutValidator(capabilities: .modifierOnlyKeys).issues(
        for: combination, bindingID: GlobalShortcutController.recordBindingID,
        registered: systemShortcuts),
      for: GlobalShortcutSetting(modifierKey: key, mode: mode))
    return issues.first.map { ShortcutRecordingIssue($0) }
  }

  /// `NSEvent` の修飾キーを UtterCore の型にする。Caps Lock・テンキー・Help のビットは使わない（左右は区別しない）。
  static func modifiers(from flags: NSEvent.ModifierFlags) -> ShortcutModifiers {
    let flags = flags.intersection(.deviceIndependentFlagsMask)
    var result: ShortcutModifiers = []
    if flags.contains(.command) { result.insert(.command) }
    if flags.contains(.option) { result.insert(.option) }
    if flags.contains(.control) { result.insert(.control) }
    if flags.contains(.shift) { result.insert(.shift) }
    if flags.contains(.function) { result.insert(.function) }
    return result
  }

  // MARK: - 表示

  /// 設定画面に出す現在の割当（例: `⌥⌘R`）。未設定なら「未設定」。
  static func displayText(for combination: KeyCombination?) -> String {
    combination.map { ShortcutNotation.display($0) } ?? "未設定"
  }

  /// 記録中に、現在の割当の代わりに出す短い表示。案内（`promptText` / `modifierOnlyPromptText`）は行の下に出す。
  /// 長い案内を割当の欄に入れると、折り返さない欄が幅を取り、行の説明が細く縦に伸びるため
  static let waitingText = "キー入力を待っています…"
  /// 記録中に出す案内
  static let promptText = "割り当てるキーを押してください（Esc で取り消し）"
  /// 修飾キー単独も受け付けるときの記録中の案内
  static let modifierOnlyPromptText = "割り当てるキーを押すか、修飾キー1つを押して離してください（Esc で取り消し）"
}

/// 記録したキー入力を録音ショートカットにできない理由（REC-01, REC-02）。利用者の入力したキーは含めない。
enum ShortcutRecordingIssue: Error, Hashable, Sendable {
  /// 修飾キーだけを押して離した。修飾キー単独を扱わない割当（Edit Mode のショートカット）
  case modifierOnly
  /// 修飾キー単独で、修飾キーを2つ以上押した・左右を決められない（#390）
  case multipleModifiers
  /// Fn / 地球儀キーを含む
  case functionModifier
  /// 対応表にないキー
  case unsupportedKey
  /// F1〜F20 以外のキーで、Command・Option・Control のいずれも含まない
  case missingModifier
  /// 修飾キーなしの Esc（セッション中のキャンセルに予約）
  case reservedForCancel
  /// 有効なシステムのショートカットと重なる
  case conflictsWithSystemShortcut
  /// 修飾キー単独の Push-to-talk で、その修飾キーを含むシステムのショートカットと重なる（#390）
  case modifierOverlapsSystemShortcut
  /// Fn 単独の Push-to-talk。Fn+← などの普段の操作で録音が始まるため受け付けない（Toggle だけ）
  case functionPushToTalk
  /// Fn＋キーで、Fn と組み合わせられないキー（英字・数字以外, #469）
  case unsupportedFunctionChordKey
  /// macOS が地球儀キーで使う組み合わせ（Fn＋E の絵文字など, #469）
  case systemGlobeChord

  init(_ issue: HotKeySpecIssue) {
    switch issue {
    case .modifierOnly: self = .modifierOnly
    case .functionModifier: self = .functionModifier
    case .unsupportedKey: self = .unsupportedKey
    case .missingModifier: self = .missingModifier
    case .unsupportedFunctionChordKey: self = .unsupportedFunctionChordKey
    case .systemGlobeChord: self = .systemGlobeChord
    }
  }

  init(_ issue: ShortcutValidationIssue) {
    switch issue {
    case .modifierOnlyUnsupported: self = .modifierOnly
    case .reservedForCancel: self = .reservedForCancel
    case .conflict(_, .identical): self = .conflictsWithSystemShortcut
    case .conflict(_, .modifierOverlap): self = .modifierOverlapsSystemShortcut
    }
  }

  /// 画面に出す文言。押されたキーは埋め込まない
  var message: String {
    switch self {
    case .modifierOnly:
      "修飾キーだけでは割り当てられません。修飾キーを押しながらほかのキーを押してください。"
    case .multipleModifiers:
      "修飾キーだけで割り当てるときは、Fn か右 Option などの修飾キーを1つだけ押して離してください。"
    case .functionModifier:
      "録音ショートカットの Fn（地球儀キー）は、「押して開始、もう一度押して停止」で単独のときだけ割り当てられます。Fn＋キーは Edit Mode・翻訳・気軽に聞くに割り当てられます。"
    case .unsupportedKey:
      "このキーには対応していません。英数字・Space・Return・Tab・Delete・矢印・F1〜F20 などを使ってください。"
    case .missingModifier:
      "Command・Option・Control のいずれかと組み合わせてください（F1〜F20 は単独でも使えます）。"
    case .reservedForCancel:
      "Esc は録音のキャンセルに使います。"
    case .conflictsWithSystemShortcut:
      "システムのショートカットと重なっています。システム設定で外すか、別の組み合わせにしてください。"
    case .modifierOverlapsSystemShortcut:
      "この修飾キーを含むシステムのショートカットと重なるため、「押している間だけ録音」では使えません。「音声入力」の「録音のしかた」を「押して開始、もう一度押して停止」にするか、別のキーにしてください。"
    case .functionPushToTalk:
      "Fn は Fn+← などの普段の操作にも使うため、「押している間だけ録音」では使えません。「音声入力」の「録音のしかた」を「押して開始、もう一度押して停止」にするか、別のキーにしてください。"
    case .unsupportedFunctionChordKey:
      "Fn と組み合わせられるのは英字・数字のキーです。"
    case .systemGlobeChord:
      "macOS が地球儀キーで使う組み合わせ（Fn＋E の絵文字など）です。別のキーにしてください。"
    }
  }
}
