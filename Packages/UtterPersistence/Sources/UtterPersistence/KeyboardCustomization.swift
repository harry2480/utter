import Foundation

/// キーボードのカスタムタブ・カスタムキーと着せ替え（iOS-IME-06, iAC-17, #284）。
///
/// 本体アプリの設定で作り、App Group のファイル（`KeyboardCustomizationStore`）でキーボードと共有する。
/// キーボードは表示のたびに読み、azooKey のカスタムタブ（CustardKit）とテーマに組み立て直す。
/// 本体アプリには azooKey のコード（変換エンジンに依存する画面の部品）を入れないため、utter の型で持つ。
/// 保存形式に版を持ち、知らない値は既定で読む（読めない値の要素は捨てる）
public struct KeyboardCustomization: Codable, Hashable, Sendable {
  /// 今の保存形式の版
  public static let currentVersion = 1

  /// カスタムタブ（タブバーに並べる順）
  public var tabs: [KeyboardCustomTab]
  /// 作った着せ替え
  public var themes: [KeyboardTheme]
  /// 使う着せ替え。`nil` なら既定の見た目
  public var selectedThemeID: UUID?

  public init(
    tabs: [KeyboardCustomTab] = [], themes: [KeyboardTheme] = [], selectedThemeID: UUID? = nil
  ) {
    self.tabs = tabs
    self.themes = themes
    self.selectedThemeID = selectedThemeID
  }

  /// 使う着せ替え。選んだものが見つからなければ `nil`（既定の見た目）
  public var selectedTheme: KeyboardTheme? {
    selectedThemeID.flatMap { id in themes.first { $0.id == id } }
  }

  /// 着せ替えが使う背景画像のファイル名
  public var backgroundImageFileNames: Set<String> {
    Set(themes.compactMap(\.backgroundImageFileName))
  }

  private enum CodingKeys: String, CodingKey {
    case version, tabs, themes, selectedThemeID
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    tabs =
      (try? container.decodeIfPresent([Lossy<KeyboardCustomTab>].self, forKey: .tabs))?
      .compactMap(\.value) ?? []
    themes =
      (try? container.decodeIfPresent([Lossy<KeyboardTheme>].self, forKey: .themes))?
      .compactMap(\.value) ?? []
    selectedThemeID = try? container.decodeIfPresent(UUID.self, forKey: .selectedThemeID)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(Self.currentVersion, forKey: .version)
    try container.encode(tabs, forKey: .tabs)
    try container.encode(themes, forKey: .themes)
    try container.encodeIfPresent(selectedThemeID, forKey: .selectedThemeID)
  }
}

/// カスタムタブ。行と列の格子にキーを並べる（iOS-IME-06）
public struct KeyboardCustomTab: Codable, Hashable, Sendable, Identifiable {
  /// 行・列の数の範囲
  public static let rowRange = 1...6
  public static let columnRange = 1...8

  public var id: UUID
  /// タブバーに出す名前（編集中の値。空白だけのときは `displayName` を使う）
  public var name: String
  public var rowCount: Int
  public var columnCount: Int
  /// 左上から行ごとに並べたキー。数は `rowCount × columnCount`（`normalized()` でそろえる）
  public var keys: [KeyboardCustomKey]

  public init(
    id: UUID = UUID(), name: String, rowCount: Int = 4, columnCount: Int = 5,
    keys: [KeyboardCustomKey] = []
  ) {
    self.id = id
    self.name = name
    self.rowCount = rowCount
    self.columnCount = columnCount
    self.keys = keys
    self = normalized()
  }

  /// 表示する名前。前後の空白を除き、空なら「タブ」
  public var displayName: String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "タブ" : trimmed
  }

  /// 行・列を範囲に収め、キーの数を格子に合わせる（足りなければ空のキーを足し、余れば捨てる）
  public func normalized() -> KeyboardCustomTab {
    var tab = self
    tab.rowCount = min(max(rowCount, Self.rowRange.lowerBound), Self.rowRange.upperBound)
    tab.columnCount = min(
      max(columnCount, Self.columnRange.lowerBound), Self.columnRange.upperBound)
    let count = tab.rowCount * tab.columnCount
    if tab.keys.count < count {
      tab.keys += Array(repeating: .empty, count: count - tab.keys.count)
    } else if tab.keys.count > count {
      tab.keys.removeLast(tab.keys.count - count)
    }
    return tab
  }

  /// 行・列の数を変える。残る位置（行・列）のキーはそのまま残す
  public func resized(rowCount newRows: Int, columnCount newColumns: Int) -> KeyboardCustomTab {
    let rows = min(max(newRows, Self.rowRange.lowerBound), Self.rowRange.upperBound)
    let columns = min(max(newColumns, Self.columnRange.lowerBound), Self.columnRange.upperBound)
    var keys: [KeyboardCustomKey] = []
    for row in 0..<rows {
      for column in 0..<columns {
        keys.append(
          row < rowCount && column < columnCount ? self.keys[row * columnCount + column] : .empty)
      }
    }
    var tab = self
    tab.rowCount = rows
    tab.columnCount = columns
    tab.keys = keys
    return tab
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, rowCount, columnCount, keys
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
    rowCount = (try? container.decodeIfPresent(Int.self, forKey: .rowCount)) ?? 4
    columnCount = (try? container.decodeIfPresent(Int.self, forKey: .columnCount)) ?? 5
    keys =
      (try? container.decodeIfPresent([Lossy<KeyboardCustomKey>].self, forKey: .keys))?
      .map { $0.value ?? .empty } ?? []
    self = normalized()
  }
}

/// カスタムキー（iOS-IME-06）
public struct KeyboardCustomKey: Codable, Hashable, Sendable {
  /// キーの働き
  public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
    /// 何もしない空のキー（キーを出さない）
    case empty
    /// 文字を入れる（フリックで別の文字も入れられる）
    case input
    /// 1文字消す
    case delete
    /// 空白
    case space
    /// 改行・確定
    case enter
    /// カーソルを左へ
    case cursorLeft
    /// カーソルを右へ
    case cursorRight
    /// 日本語の入力（あいう）のタブへ戻る
    case backToJapanese
  }

  /// フリックの向き
  public enum FlickDirection: String, Codable, Hashable, Sendable, CaseIterable {
    case left, top, right, bottom
  }

  /// フリックで入れる文字
  public struct Flick: Codable, Hashable, Sendable {
    /// キーに出す文字（空なら入れる文字を出す）
    public var label: String
    /// 入れる文字
    public var input: String

    public init(label: String = "", input: String) {
      self.label = label
      self.input = input
    }

    /// キーに出す文字
    public var displayLabel: String { label.isEmpty ? input : label }
  }

  public static let empty = KeyboardCustomKey(kind: .empty)

  public var kind: Kind
  /// キーに出す文字（空なら入れる文字・働きの既定の表示）
  public var label: String
  /// `input` のときに入れる文字
  public var input: String
  /// `input` のときのフリック。向きごとに1つ
  public var flicks: [FlickDirection: Flick]

  public init(
    kind: Kind, label: String = "", input: String = "", flicks: [FlickDirection: Flick] = [:]
  ) {
    self.kind = kind
    self.label = label
    self.input = input
    self.flicks = flicks
  }

  /// 文字を入れるキー
  public static func input(_ input: String, label: String = "") -> KeyboardCustomKey {
    KeyboardCustomKey(kind: .input, label: label, input: input)
  }

  /// キーに出す文字（プレビュー・キーボードの表示）
  public var displayLabel: String {
    // 改行キーは azooKey のキー（入力欄に合わせて表示が変わる）を使うため、表示名を持たない
    if !label.isEmpty, kind != .enter { return label }
    switch kind {
    case .empty: return ""
    case .input: return input
    case .delete: return "削除"
    case .space: return "空白"
    case .enter: return "改行"
    case .cursorLeft: return "←"
    case .cursorRight: return "→"
    case .backToJapanese: return "あいう"
    }
  }

  private enum CodingKeys: String, CodingKey {
    case kind, label, input, flicks
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    // 知らない働き（新しい版で足したもの）は空のキーにする
    kind = (try? container.decodeIfPresent(Kind.self, forKey: .kind)) ?? .empty
    label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? ""
    input = (try? container.decodeIfPresent(String.self, forKey: .input)) ?? ""
    let rawFlicks =
      (try? container.decodeIfPresent([String: Flick].self, forKey: .flicks)) ?? [:]
    flicks = Dictionary(
      uniqueKeysWithValues: rawFlicks.compactMap { key, value in
        FlickDirection(rawValue: key).map { ($0, value) }
      })
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(kind, forKey: .kind)
    try container.encode(label, forKey: .label)
    try container.encode(input, forKey: .input)
    try container.encode(
      Dictionary(uniqueKeysWithValues: flicks.map { ($0.key.rawValue, $0.value) }),
      forKey: .flicks)
  }
}

/// 着せ替え（iOS-IME-06）。色と背景画像
public struct KeyboardTheme: Codable, Hashable, Sendable, Identifiable {
  /// 色（sRGB、各成分 0〜1）
  public struct Color: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
      self.red = Self.clamp(red)
      self.green = Self.clamp(green)
      self.blue = Self.clamp(blue)
      self.opacity = Self.clamp(opacity)
    }

    private static func clamp(_ value: Double) -> Double {
      value.isFinite ? min(max(value, 0), 1) : 0
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      self.init(
        red: try container.decode(Double.self, forKey: .red),
        green: try container.decode(Double.self, forKey: .green),
        blue: try container.decode(Double.self, forKey: .blue),
        opacity: (try? container.decodeIfPresent(Double.self, forKey: .opacity)) ?? 1)
    }

    private enum CodingKeys: String, CodingKey {
      case red, green, blue, opacity
    }
  }

  public var id: UUID
  /// 名前（編集中の値。空白だけのときは `displayName` を使う）
  public var name: String
  /// キーボードの背景
  public var backgroundColor: Color
  /// 文字のキー
  public var keyColor: Color
  /// 削除・改行などのキー
  public var specialKeyColor: Color
  /// キーの文字
  public var textColor: Color
  /// 背景画像（App Group の `KeyboardCustomization/` のファイル名）。なければ `nil`
  public var backgroundImageFileName: String?

  public init(
    id: UUID = UUID(), name: String,
    backgroundColor: Color = Color(red: 0.82, green: 0.84, blue: 0.86),
    keyColor: Color = Color(red: 1, green: 1, blue: 1),
    specialKeyColor: Color = Color(red: 0.67, green: 0.70, blue: 0.74),
    textColor: Color = Color(red: 0, green: 0, blue: 0),
    backgroundImageFileName: String? = nil
  ) {
    self.id = id
    self.name = name
    self.backgroundColor = backgroundColor
    self.keyColor = keyColor
    self.specialKeyColor = specialKeyColor
    self.textColor = textColor
    self.backgroundImageFileName = backgroundImageFileName
  }

  /// 表示する名前。前後の空白を除き、空なら「着せ替え」
  public var displayName: String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "着せ替え" : trimmed
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, backgroundColor, keyColor, specialKeyColor, textColor, backgroundImageFileName
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = KeyboardTheme(name: "")
    id = try container.decode(UUID.self, forKey: .id)
    name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
    backgroundColor =
      (try? container.decodeIfPresent(Color.self, forKey: .backgroundColor))
      ?? defaults.backgroundColor
    keyColor = (try? container.decodeIfPresent(Color.self, forKey: .keyColor)) ?? defaults.keyColor
    specialKeyColor =
      (try? container.decodeIfPresent(Color.self, forKey: .specialKeyColor))
      ?? defaults.specialKeyColor
    textColor =
      (try? container.decodeIfPresent(Color.self, forKey: .textColor)) ?? defaults.textColor
    // 別のディレクトリを指す名前は読まない（App Group の外のファイルを開かない）
    backgroundImageFileName =
      (try? container.decodeIfPresent(String.self, forKey: .backgroundImageFileName))
      .flatMap(KeyboardCustomizationStore.isValidImageFileName)
  }
}

/// カスタムタブと着せ替えの App Group のファイル（iOS-IME-06, #284）。
///
/// `KeyboardCustomization/customization.json` と背景画像（`background-<UUID>.jpg`）を置く。書くのは本体アプリだけで、
/// キーボード拡張は読むだけ。書き込みはアトミックに最初のロック解除までの保護で行う（iOS-IPC-04）
public struct KeyboardCustomizationStore: Sendable {
  /// 背景画像の大きさの上限（バイト）。これより大きいファイルは書かず、読まない
  public static let maximumImageByteCount = 4 * 1024 * 1024

  public let directory: URL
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
      directory: url.appendingPathComponent("KeyboardCustomization"),
      fileProtection: fileProtection)
  }

  /// 保存先のディレクトリを指定して初期化する（テストでは一時ディレクトリを渡す）
  public init(
    directory: URL,
    fileProtection: SharedResultFileProtection = .completeUntilFirstUserAuthentication
  ) {
    self.directory = directory
    self.fileProtection = fileProtection
  }

  private var fileURL: URL { directory.appendingPathComponent("customization.json") }

  /// 背景画像のファイル名として受け付けるか（`background-<UUID>.jpg` だけ）。受け付けるなら名前を、そうでなければ `nil`
  static func isValidImageFileName(_ name: String) -> String? {
    guard name.hasPrefix("background-"), name.hasSuffix(".jpg") else { return nil }
    let middle = name.dropFirst("background-".count).dropLast(".jpg".count)
    return UUID(uuidString: String(middle)) == nil ? nil : name
  }

  /// 書いてある内容。なければ `nil`
  /// - Throws: 読めなければ `SharedResultStoreError.fileAccessDenied`、復号できなければ `corruptedResult`
  public func load() throws -> KeyboardCustomization? {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
    guard let value = try? JSONDecoder().decode(KeyboardCustomization.self, from: data) else {
      throw SharedResultStoreError.corruptedResult
    }
    return value
  }

  /// 内容を書き、使わなくなった背景画像を消す（本体アプリだけ）
  /// - Parameter removingUnusedImages: 使わなくなった背景画像を消すか（保存済みの内容を読めていないときは消さない）
  /// - Throws: 書けなければ `SharedResultStoreError.fileAccessDenied`
  public func save(_ customization: KeyboardCustomization, removingUnusedImages: Bool = true) throws
  {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(customization)
      try data.write(to: fileURL, options: [.atomic, fileProtection.writingOption])
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
    if removingUnusedImages {
      removeUnusedImages(keeping: customization.backgroundImageFileNames)
    }
  }

  /// 背景画像（JPEG）を書き、そのファイル名を返す。着せ替えに名前を入れて `save` するまでは使われない
  /// - Throws: 大きすぎれば `SharedResultStoreError.corruptedResult`、書けなければ `fileAccessDenied`
  public func saveImage(_ jpegData: Data) throws -> String {
    guard jpegData.count <= Self.maximumImageByteCount else {
      throw SharedResultStoreError.corruptedResult
    }
    let name = "background-\(UUID().uuidString).jpg"
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try jpegData.write(
        to: directory.appendingPathComponent(name),
        options: [.atomic, fileProtection.writingOption])
    } catch {
      throw SharedResultStoreError.fileAccessDenied
    }
    return name
  }

  /// 背景画像のファイルの場所。受け付けない名前なら `nil`
  public func imageURL(fileName: String) -> URL? {
    Self.isValidImageFileName(fileName).map { directory.appendingPathComponent($0) }
  }

  /// 背景画像を読む。ない・大きすぎる・受け付けない名前なら `nil`
  public func imageData(fileName: String) -> Data? {
    guard let url = imageURL(fileName: fileName),
      let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size <= Self.maximumImageByteCount
    else { return nil }
    return try? Data(contentsOf: url)
  }

  /// `keeping` にない背景画像を消す
  public func removeUnusedImages(keeping names: Set<String>) {
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)
    else { return }
    for file in files
    where Self.isValidImageFileName(file.lastPathComponent) != nil
      && !names.contains(file.lastPathComponent)
    {
      try? FileManager.default.removeItem(at: file)
    }
  }
}
