import AzooKeyUtils
import Foundation
import UtterPersistence

/// 本体アプリで変えたキーボードの設定を、azooKey の設定（キーボード拡張自身の UserDefaults）に写す（iOS-IME-04・07, iAC-15, #283）。
/// 辞書の読みのある語（iOS-IME-05, #285）も、同じ条件で読む。
///
/// 表示のたびに App Group のファイルを読み、文字の面を出す前に呼ぶ。azooKey は設定を変換・表示のたびに読むため、上流のコードは変えない。
/// - 入力方式は、キーボードの上の行のボタンで選んだ方式を覚え、本体アプリの設定を後から変えたらそちらを使う（`KeyboardInputStyleChoice`）
/// - フルアクセスがない・読めないときは既定（ライブ変換オン・学習オフ。入力方式はキーボード上で選んでいればその方式、なければフリック）で動き、学習しない。「学習を消す」も実行しない
///   （学習のデータは残し、次に設定を読めたときに消す, iOS-IME-04）
/// - 学習のデータは azooKey がキーボード拡張自身の Library に置く（App Group に置かない）。iOS の既定の保護（最初のロック解除まで）で守られる
/// - 「学習を消す」は、表示のときに学習のファイルを直接消す（`KeyboardLearningData`）。消せたときだけ実行済みとして記録する
@MainActor
enum AzooKeyInputSettings {
  /// 実行した「学習を消す」の識別子（キーボード拡張自身の UserDefaults）
  static let performedLearningResetKey = "utter.keyboard.performedLearningResetID"

  /// キーボード上で選んだ入力方式（キーボード拡張自身の UserDefaults）。選んでいなければ値がない
  static let chosenInputStyleKey = "utter.keyboard.chosenInputStyle"
  /// キーボード上で入力方式を選んだ時刻（キーボード拡張自身の UserDefaults）。選んでいなければ値がない
  static let chosenInputStyleAtKey = "utter.keyboard.chosenInputStyleAt"
  /// 最後に読めた本体アプリの入力方式（キーボード拡張自身の UserDefaults）
  static let lastSeenAppInputStyleKey = "utter.keyboard.lastSeenAppInputStyle"
  /// 最後に読めた本体アプリの入力方式の変更の識別子（キーボード拡張自身の UserDefaults）。古い保存形式のときは値がない
  static let lastSeenAppInputStyleChangeKey = "utter.keyboard.lastSeenAppInputStyleChangeID"

  /// 今使っている入力方式（`apply` か `chooseInputStyle` で決めた値）
  private(set) static var inputStyle: KeyboardInputStyle = KeyboardInputSettings.default.inputStyle

  /// azooKey が学習を置く、キーボード拡張自身の Library（Vendor の `InputManager.memoryDirectoryURL` と同じ）
  static var learningDirectory: URL {
    FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
  }

  /// 設定を読んで azooKey に写す
  /// - Parameters:
  ///   - store: App Group のファイル。App Group を設定していなければ `nil`（本体アプリも書かないので既定で動く）
  ///   - hasFullAccess: キーボードにフルアクセスがあるか
  ///   - defaults: 実行した「学習を消す」を覚える場所
  /// - Returns: 使った設定
  @discardableResult
  static func apply(
    store: KeyboardInputSettingsStore?, hasFullAccess: Bool, defaults: UserDefaults = .standard
  ) -> KeyboardInputSettingsResolution {
    let performed = defaults.string(forKey: performedLearningResetKey).flatMap(
      UUID.init(uuidString:))
    let resolution = KeyboardInputSettingsResolution.resolve(
      store: store, hasFullAccess: hasFullAccess, performedLearningResetID: performed)

    // 入力方式は、キーボード上で選んだ方式と本体アプリの設定の、後から変えたほうを使う（iOS-IME-01・07）。
    // 設定を読めなかったとき（フルアクセスがない・App Group がない・壊れている）は、本体アプリの設定が変わったとは見なさない
    var choice = inputStyleChoice(in: defaults)
    inputStyle = choice.resolve(
      appStyle: resolution.appInputStyle, appChangeID: resolution.appInputStyleChangeID,
      appChangedAt: resolution.appInputStyleChangedAt)
    save(choice, in: defaults)
    applyLayout(inputStyle)
    LiveConversionInputMode.value = resolution.settings.liveConversion
    // オフ（既定・読めないとき）は「新たに学習せず、これまでの学習も反映しない」
    LearningTypeSetting.value = resolution.usesLearning ? .inputAndOutput : .nothing
    if let resetID = resolution.learningResetToPerform {
      // 学習のファイルを直接消す（辞書を読む前の仮の変換器では azooKey のリセットが空振りするため）。消せたときだけ実行済みとして記録し、
      // 消せなければ次の表示でやり直す。動いているプロセスの変換器が持つ学習も捨てるよう、azooKey のリセットの合図も立てる
      if (try? KeyboardLearningData.removeAll(in: learningDirectory)) != nil {
        MemoryResetCondition.set(value: .need)
        defaults.set(resetID.uuidString, forKey: performedLearningResetKey)
      }
    }
    return resolution
  }

  /// キーボード上で入力方式を選ぶ。次の表示でも使う（本体アプリの設定を後から変えたら、そちらを使う）。
  /// 今の方式を選んだときは覚え直さず、配列だけを今の方式に合わせ直す（タブバーなどで別の配列へ移っていても戻れるように）
  static func chooseInputStyle(_ style: KeyboardInputStyle, defaults: UserDefaults = .standard) {
    if style != inputStyle {
      var choice = inputStyleChoice(in: defaults)
      choice.choose(style)
      save(choice, in: defaults)
      inputStyle = style
    }
    applyLayout(style)
  }

  /// 日本語と英語の配列を、入力方式に合わせる（iOS-IME-01）。
  /// azooKey は英語の配列を別の設定に持つため、日本語だけ変えると、ローマ字のときも英語はフリックのままになる
  private static func applyLayout(_ style: KeyboardInputStyle) {
    JapaneseKeyboardLayout.value = style == .roman ? .qwerty : .flick
    EnglishKeyboardLayout.value = JapaneseKeyboardLayout.value
  }

  private static func inputStyleChoice(in defaults: UserDefaults) -> KeyboardInputStyleChoice {
    KeyboardInputStyleChoice(
      chosenOnKeyboard: defaults.string(forKey: chosenInputStyleKey).flatMap(
        KeyboardInputStyle.init(rawValue:)),
      chosenOnKeyboardAt: defaults.object(forKey: chosenInputStyleAtKey) as? Date,
      lastSeenAppStyle: defaults.string(forKey: lastSeenAppInputStyleKey).flatMap(
        KeyboardInputStyle.init(rawValue:)),
      lastSeenAppChangeID: defaults.string(forKey: lastSeenAppInputStyleChangeKey).flatMap(
        UUID.init(uuidString:)))
  }

  private static func save(_ choice: KeyboardInputStyleChoice, in defaults: UserDefaults) {
    if let chosen = choice.chosenOnKeyboard {
      defaults.set(chosen.rawValue, forKey: chosenInputStyleKey)
    } else {
      defaults.removeObject(forKey: chosenInputStyleKey)
    }
    if let chosenAt = choice.chosenOnKeyboardAt {
      defaults.set(chosenAt, forKey: chosenInputStyleAtKey)
    } else {
      defaults.removeObject(forKey: chosenInputStyleAtKey)
    }
    if let seen = choice.lastSeenAppStyle {
      defaults.set(seen.rawValue, forKey: lastSeenAppInputStyleKey)
      if let changeID = choice.lastSeenAppChangeID {
        defaults.set(changeID.uuidString, forKey: lastSeenAppInputStyleChangeKey)
      } else {
        defaults.removeObject(forKey: lastSeenAppInputStyleChangeKey)
      }
    }
  }

  /// 変換の候補に足す、本体アプリの辞書の読みのある語（iOS-IME-05, iAC-16, #285）。
  ///
  /// 設定と同じく、フルアクセスがない・読めないときは足さない（空を返し、前に足した語も外す）
  static func userWords(
    store: KeyboardUserDictionaryStore?, hasFullAccess: Bool
  ) -> [(reading: String, word: String)] {
    guard hasFullAccess, let entries = try? store?.load() else { return [] }
    return entries.map { (reading: $0.reading, word: $0.spelling) }
  }
}
