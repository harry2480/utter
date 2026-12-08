import Foundation

/// 文字の面の入力方式（iOS-IME-01・07）
public enum KeyboardInputStyle: String, Codable, Hashable, Sendable, CaseIterable {
  /// フリック（12キー）。既定
  case flick
  /// ローマ字（QWERTY）
  case roman
}

/// キーボードの文字の面の設定（iOS-IME-04・07, iAC-15, #283）。
///
/// 本体アプリの設定画面で変え、App Group のファイルでキーボードと共有する。キーボードは表示のたびに読む。
/// 学習のデータそのものは持たない（学習はキーボード拡張自身の領域に置き、App Group に置かない, iOS-IPC-04）。
/// 保存形式に版を持ち、ない値・読めない値は既定で読む
public struct KeyboardInputSettings: Codable, Hashable, Sendable {
  /// 今の保存形式の版
  public static let currentVersion = 1

  /// 何も設定していないとき・設定を読めないときの値（フリック・ライブ変換オン・学習オフ）
  public static let `default` = KeyboardInputSettings()

  /// 保存形式の版
  public var version: Int
  /// 入力方式の既定
  public var inputStyle: KeyboardInputStyle
  /// 本体アプリで入力方式を選ぶたびに（今の値を選び直したときも）新しくなる。キーボードは前回に読んだものと違えば、
  /// キーボード上で選んだ方式より本体アプリの設定を使う（`KeyboardInputStyleChoice`）。古い保存形式にはない
  public var inputStyleChangeID: UUID?
  /// 本体アプリで最後に入力方式を選んだ時刻。キーボードが初めて設定を読めたとき（フルアクセスがなかった間にキーボード上で選んでいたなど）に、
  /// キーボード上で選んだ時刻と比べて後から変えたほうを使う（`KeyboardInputStyleChoice`）。古い保存形式にはない
  public var inputStyleChangedAt: Date?
  /// ライブ変換
  public var liveConversion: Bool
  /// 学習（選んだ候補で並びを変える）。既定はオフ
  public var learningEnabled: Bool
  /// 「学習を消す」を押すたびに新しくなる。キーボードは前回に実行したものと違えば、次の表示で学習を消す
  public var learningResetID: UUID?

  public init(
    inputStyle: KeyboardInputStyle = .flick,
    inputStyleChangeID: UUID? = nil,
    inputStyleChangedAt: Date? = nil,
    liveConversion: Bool = true,
    learningEnabled: Bool = false,
    learningResetID: UUID? = nil
  ) {
    self.version = Self.currentVersion
    self.inputStyle = inputStyle
    self.inputStyleChangeID = inputStyleChangeID
    self.inputStyleChangedAt = inputStyleChangedAt
    self.liveConversion = liveConversion
    self.learningEnabled = learningEnabled
    self.learningResetID = learningResetID
  }

  private enum CodingKeys: String, CodingKey {
    case version, inputStyle, inputStyleChangeID, inputStyleChangedAt, liveConversion,
      learningEnabled
    case learningResetID
  }

  /// ない値・知らない値（新しい版で足した入力方式など）は既定で読む
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = Self.default
    version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
    inputStyle =
      (try? container.decodeIfPresent(KeyboardInputStyle.self, forKey: .inputStyle))
      ?? defaults.inputStyle
    inputStyleChangeID = try? container.decodeIfPresent(UUID.self, forKey: .inputStyleChangeID)
    inputStyleChangedAt = try? container.decodeIfPresent(Date.self, forKey: .inputStyleChangedAt)
    liveConversion =
      (try? container.decodeIfPresent(Bool.self, forKey: .liveConversion))
      ?? defaults.liveConversion
    learningEnabled =
      (try? container.decodeIfPresent(Bool.self, forKey: .learningEnabled))
      ?? defaults.learningEnabled
    learningResetID = try? container.decodeIfPresent(UUID.self, forKey: .learningResetID)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(Self.currentVersion, forKey: .version)
    try container.encode(inputStyle, forKey: .inputStyle)
    try container.encodeIfPresent(inputStyleChangeID, forKey: .inputStyleChangeID)
    try container.encodeIfPresent(inputStyleChangedAt, forKey: .inputStyleChangedAt)
    try container.encode(liveConversion, forKey: .liveConversion)
    try container.encode(learningEnabled, forKey: .learningEnabled)
    try container.encodeIfPresent(learningResetID, forKey: .learningResetID)
  }
}

/// キーボードが表示のときに使う設定（iOS-IME-04・07, iAC-15）
public struct KeyboardInputSettingsResolution: Hashable, Sendable {
  /// 使う設定
  public let settings: KeyboardInputSettings
  /// 学習を使うか（読み・書きとも）
  public let usesLearning: Bool
  /// 今回の表示で学習を消すときの `learningResetID`。消さないときは `nil`
  public let learningResetToPerform: UUID?
  /// 本体アプリの入力方式の設定。読めなかったとき（フルアクセスがない・App Group がない・読めない・壊れている）は `nil`。
  /// 一度も保存していなければ（ファイルがない）既定（フリック）
  public let appInputStyle: KeyboardInputStyle?
  /// 本体アプリで最後に入力方式を選んだときの識別子。読めなかったとき・古い保存形式のときは `nil`
  public let appInputStyleChangeID: UUID?
  /// 本体アプリで最後に入力方式を選んだ時刻。読めなかったとき・古い保存形式のときは `nil`
  public let appInputStyleChangedAt: Date?

  /// App Group のファイルを読んで、使う値を決める（キーボードが表示のたびに呼ぶ）
  /// - Parameters:
  ///   - store: App Group のファイル。App Group を設定していなければ `nil`（本体アプリも書かないので既定で動く）
  ///   - hasFullAccess: キーボードにフルアクセスがあるか。ないときはファイルを読まない
  ///   - performedLearningResetID: 前回までに実行した「学習を消す」
  public static func resolve(
    store: KeyboardInputSettingsStore?, hasFullAccess: Bool, performedLearningResetID: UUID?
  ) -> KeyboardInputSettingsResolution {
    guard hasFullAccess, let store else {
      return resolve(
        loaded: .success(nil), hasFullAccess: hasFullAccess,
        performedLearningResetID: performedLearningResetID, isStoreAvailable: false)
    }
    return resolve(
      loaded: Result { try store.load() }, hasFullAccess: true,
      performedLearningResetID: performedLearningResetID)
  }

  /// 表示のたびに、読んだ設定から使う値を決める。
  ///
  /// - フルアクセスがない・読めないときは既定の設定で動き、学習を使わない。「学習を消す」も実行せず、データは残す
  ///   （次に設定を読めたときに消す, iOS-IME-04）
  /// - 一度も保存していなければ（ファイルがない）既定の設定
  /// - Parameters:
  ///   - loaded: ファイルを読んだ結果。ファイルがなければ `.success(nil)`
  ///   - hasFullAccess: キーボードにフルアクセスがあるか
  ///   - performedLearningResetID: 前回までに実行した「学習を消す」
  ///   - isStoreAvailable: App Group のファイルがあるか。ないときは本体アプリの入力方式を読めなかったとする
  public static func resolve(
    loaded: Result<KeyboardInputSettings?, any Error>, hasFullAccess: Bool,
    performedLearningResetID: UUID?, isStoreAvailable: Bool = true
  ) -> KeyboardInputSettingsResolution {
    guard hasFullAccess, case .success(let stored) = loaded else {
      return KeyboardInputSettingsResolution(
        settings: .default, usesLearning: false, learningResetToPerform: nil,
        appInputStyle: nil, appInputStyleChangeID: nil, appInputStyleChangedAt: nil)
    }
    let settings = stored ?? .default
    let reset = settings.learningResetID.flatMap { $0 == performedLearningResetID ? nil : $0 }
    return KeyboardInputSettingsResolution(
      settings: settings, usesLearning: settings.learningEnabled, learningResetToPerform: reset,
      appInputStyle: isStoreAvailable ? settings.inputStyle : nil,
      appInputStyleChangeID: isStoreAvailable ? settings.inputStyleChangeID : nil,
      appInputStyleChangedAt: isStoreAvailable ? settings.inputStyleChangedAt : nil)
  }
}

/// キーボードの設定の App Group のファイル（iOS-IME-07, #283）。
///
/// 書くのは本体アプリだけで、キーボード拡張は `load()` で読むだけ。小さなファイルなので同期で読み書きし、
/// 書き込みはアトミックに最初のロック解除までの保護で行う（iOS-IPC-04）
public struct KeyboardInputSettingsStore: Sendable {
  private let directory: URL
  private let fileProtection: SharedResultFileProtection

  /// App Group のディレクトリを使う。コンテナを取得できなければ `nil`
  public init?(
    groupIdentifier: String,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    guard
      let url = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupIdentifier)
    else { return nil }
    self.init(
      directory: url.appendingPathComponent("KeyboardSettings"), fileProtection: fileProtection)
  }

  /// 保存先のディレクトリを指定して初期化する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  private var fileURL: URL { directory.appendingPathComponent("settings.json") }

  /// 書いてある設定。なければ `nil`
  /// - Throws: 読めなければ `SharedResultStoreError.fileAccessDenied`、復号できなければ `corruptedResult`
  public func load() throws -> KeyboardInputSettings? {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
    guard let settings = try? JSONDecoder().decode(KeyboardInputSettings.self, from: data) else {
      throw SharedResultStoreError.corruptedResult
    }
    return settings
  }

  /// 設定を書く（本体アプリだけ）
  /// - Throws: 書けなければ `SharedResultStoreError.fileAccessDenied`
  public func save(_ settings: KeyboardInputSettings) throws {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(settings)
      try data.write(to: fileURL, options: [.atomic, fileProtection.writingOption])
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
  }
}

/// キーボード拡張自身の領域にある、かな漢字変換の学習のファイル（iOS-IME-04, #283）。
///
/// 「学習を消す」を、変換器の状態（辞書を読み込む前の仮の変換器・作り直し）に左右されずに確実に実行するため、
/// キーボードを表示するときにファイルを直接消す。対象は azooKey の変換エンジンが学習に使うファイル
/// （`LongTermLearningMemory.reset` と同じ拡張子）だけで、ほかのファイルは消さない
public enum KeyboardLearningData {
  /// 学習のファイルの名前の終わり（一時ファイル・中断の印・古い形式を含む）
  static let fileSuffixes = [
    ".loudstxt3", ".loudschars2", ".memorymetadata", ".louds",
    ".loudstxt3.2", ".loudschars2.2", ".memorymetadata.2", ".louds.2",
    ".pause", "learningMemory.txt",
  ]

  /// `directory` の直下にある学習のファイルを消す。ディレクトリがなければ何もしない
  /// - Throws: 一覧を読めない・消せないとき（呼ぶ側は、消せたときだけ実行済みとして記録する）
  public static func removeAll(in directory: URL) throws {
    let files: [URL]
    do {
      files = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return
    }
    for file in files where fileSuffixes.contains(where: file.lastPathComponent.hasSuffix) {
      try FileManager.default.removeItem(at: file)
    }
  }
}
