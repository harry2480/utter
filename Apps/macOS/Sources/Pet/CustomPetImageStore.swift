import Foundation
import UtterCore

/// 自作のペットの識別子（PET-02, #322）。設定の `petID` にそのまま保存する。
///
/// 組み込みのペット（`PetKind`）と見分けるため `custom-` で始め、続きは UUID にする。
/// 設定から読んだ値を保存先のフォルダ名に使うため、この形でない値は受け付けない（ほかの場所を指させない）
struct CustomPetID: Hashable, Sendable {
  static let prefix = "custom-"

  let rawValue: String

  /// 新しい識別子を作る
  init() {
    rawValue = Self.prefix + UUID().uuidString.lowercased()
  }

  /// 設定の識別子から読む。自作のペットの形でなければ nil
  init?(rawValue: String) {
    guard rawValue.hasPrefix(Self.prefix),
      let uuid = UUID(uuidString: String(rawValue.dropFirst(Self.prefix.count))),
      rawValue == Self.prefix + uuid.uuidString.lowercased()
    else { return nil }
    self.rawValue = rawValue
  }
}

/// 自作のペットの画像を取り込めなかった理由（#322）。ファイル名・パス・画像の中身は持たない
enum CustomPetImageError: Error, Equatable, Sendable {
  /// 待機の状態（`idle`）の画像がない
  case missingIdleImage
  /// PNG・JPEG でない
  case unsupportedFormat
  /// ファイル・画素数が大きすぎる
  case fileTooLarge
  /// 画像として読めない（壊れている）
  case unreadableImage
  /// 保存できなかった
  case saveFailed
  /// 削除できなかった
  case deleteFailed

  /// 画面に出す理由。ファイル名を出さない
  var message: String {
    switch self {
    case .missingIdleImage: "待機中の画像を選んでください。"
    case .unsupportedFormat: "PNG か JPEG の画像を選んでください。"
    case .fileTooLarge:
      "画像が大きすぎます（\(CustomPetImageLimits.maximumFileBytes / 1_000_000) MB・"
        + "\(CustomPetImageLimits.maximumSourcePixels / 10_000) 万画素まで）。"
    case .unreadableImage: "画像を読み込めませんでした。壊れていないか確かめてください。"
    case .saveFailed: "画像を保存できませんでした。"
    case .deleteFailed: "ペットを削除できませんでした。"
    }
  }
}

/// 取り込める画像の上限（#322）
enum CustomPetImageLimits {
  /// ファイルの大きさの上限（バイト）。写真をそのまま選んでも収まる大きさにする
  static let maximumFileBytes = 10_000_000
  /// 縮小後の最大辺（ピクセル）。いちばん大きいペット（64pt）を Retina（2倍）で描いても余裕がある大きさ
  static let maximumPixelEdge = 256
  /// 元の画像の画素数の上限。単色の画像などはファイルが小さくても縦横が大きく、縮小のために展開するとメモリを大きく使うため、
  /// 展開する前に縦×横で断る（5000 万画素。今の写真の多くは収まる）
  static let maximumSourcePixels = 50_000_000
}

/// 取り込める画像の形式（#322）。中身の先頭のバイトで見分け、拡張子は見ない
enum CustomPetImageFormat: Sendable {
  case png
  case jpeg

  private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  private static let jpegSignature: [UInt8] = [0xFF, 0xD8, 0xFF]

  /// 先頭のバイトから形式を決める。PNG・JPEG でなければ nil
  init?(sniffing data: Data) {
    if data.starts(with: Self.pngSignature) {
      self = .png
    } else if data.starts(with: Self.jpegSignature) {
      self = .jpeg
    } else {
      return nil
    }
  }
}

/// 画像を縮小して PNG にする処理（OS の画像処理を分けるための protocol, #322）
protocol CustomPetImageProcessing: Sendable {
  /// 画像を、長い辺が `maximumPixelEdge` 以下になるよう縮小し（小さければそのまま）、PNG にして返す。
  /// 画像として読めなければ `CustomPetImageError.unreadableImage`、画素数が上限を超えていれば `.fileTooLarge`、
  /// PNG に書き出せなければ `.saveFailed` を投げる
  func normalizedPNG(from data: Data, maximumPixelEdge: Int) throws -> Data
}

/// 自作のペットの画像の取り込み・読み込み・削除（PET-02, #322）。
///
/// 保存先は `~/Library/Application Support/utter/Pets/<id>/<状態>.png`。iCloud Drive の同期の対象（デスクトップ・書類）に置かず、
/// 外へも送らない。画像はどれも縮小して PNG に作り直してから保存する（元のファイルの付加情報を残さない）。
/// 取り込むのは利用者が選んだファイルだけ（アプリは App Sandbox を使っていない）。
/// ファイル名・パス・画像の中身はログやエラーに出さない
struct CustomPetImageStore: Sendable {
  /// 各ペットのフォルダを置くフォルダ
  let directory: URL
  private let processor: any CustomPetImageProcessing

  init(directory: URL, processor: any CustomPetImageProcessing) {
    self.directory = directory
    self.processor = processor
  }

  /// アプリの保存先（`~/Library/Application Support/utter/Pets`）を使う
  static func standard(processor: any CustomPetImageProcessing) throws -> CustomPetImageStore {
    let base = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return CustomPetImageStore(
      directory: base.appending(path: "utter", directoryHint: .isDirectory)
        .appending(path: "Pets", directoryHint: .isDirectory),
      processor: processor)
  }

  /// 状態ごとに選んだ画像を取り込み、新しい自作のペットとして保存する。
  ///
  /// 待機（`idle`）の画像は必須で、ほかの状態は任意。どれか1枚でも取り込めなければ何も保存しない
  @discardableResult
  func importPet(images: [PetMood: URL]) throws -> CustomPetID {
    guard images[.idle] != nil else { throw CustomPetImageError.missingIdleImage }
    // 先にすべて検証・変換してから書き込み、途中で失敗したときに半端なペットを残さない
    var converted: [PetMood: Data] = [:]
    for (mood, url) in images {
      converted[mood] = try normalizedImage(at: url)
    }

    let id = CustomPetID()
    let fileManager = FileManager.default
    let staging = directory.appending(
      path: ".staging-\(id.rawValue)", directoryHint: .isDirectory)
    do {
      try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
      for (mood, data) in converted {
        try data.write(to: Self.fileURL(in: staging, mood: mood), options: .atomic)
      }
      try fileManager.moveItem(at: staging, to: folder(for: id))
    } catch {
      try? fileManager.removeItem(at: staging)
      throw CustomPetImageError.saveFailed
    }
    return id
  }

  /// 保存してある自作のペット。フォルダの作成日時の順（新しく取り込んだものが後ろ。同じ日時なら識別子の順）
  func pets() -> [CustomPetID] {
    let fileManager = FileManager.default
    guard
      let entries = try? fileManager.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.creationDateKey],
        options: [.skipsHiddenFiles])
    else { return [] }
    return
      entries
      .compactMap { url -> (CustomPetID, Date)? in
        guard let id = CustomPetID(rawValue: url.lastPathComponent),
          fileManager.fileExists(
            atPath: Self.fileURL(in: url, mood: .idle).path(percentEncoded: false))
        else { return nil }
        let created =
          (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        return (id, created)
      }
      .sorted { $0.1 == $1.1 ? $0.0.rawValue < $1.0.rawValue : $0.1 < $1.1 }
      .map(\.0)
  }

  /// その状態の画像（PNG）。状態別の画像がなければ待機の画像、どちらもなければ nil
  func imageData(for id: CustomPetID, mood: PetMood) -> Data? {
    let folder = folder(for: id)
    if let data = try? Data(contentsOf: Self.fileURL(in: folder, mood: mood)) {
      return data
    }
    guard mood != .idle else { return nil }
    return try? Data(contentsOf: Self.fileURL(in: folder, mood: .idle))
  }

  /// 画像を保存してある状態
  func storedMoods(for id: CustomPetID) -> Set<PetMood> {
    let folder = folder(for: id)
    return Set(
      PetMood.allCases.filter {
        FileManager.default.fileExists(
          atPath: Self.fileURL(in: folder, mood: $0).path(percentEncoded: false))
      })
  }

  /// 自作のペットを削除する。もうなければ何もしない
  func delete(_ id: CustomPetID) throws {
    do {
      try FileManager.default.removeItem(at: folder(for: id))
    } catch CocoaError.fileNoSuchFile {
      return
    } catch {
      throw CustomPetImageError.deleteFailed
    }
  }

  // MARK: - 内部

  private func folder(for id: CustomPetID) -> URL {
    directory.appending(path: id.rawValue, directoryHint: .isDirectory)
  }

  private static func fileURL(in folder: URL, mood: PetMood) -> URL {
    folder.appending(path: "\(mood.rawValue).png", directoryHint: .notDirectory)
  }

  /// 1枚を検証して、縮小した PNG にする
  private func normalizedImage(at url: URL) throws -> Data {
    // エイリアスでないシンボリックリンクはたどり、通常のファイルだけを読む（FIFO などで読み込みが終わらないのを防ぐ）。
    // 大きすぎるファイルは読み込む前に断る
    let file = url.resolvingSymlinksInPath()
    let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values?.isRegularFile == true else { throw CustomPetImageError.unreadableImage }
    if let size = values?.fileSize, size > CustomPetImageLimits.maximumFileBytes {
      throw CustomPetImageError.fileTooLarge
    }
    let data: Data
    do {
      data = try Data(contentsOf: file, options: .mappedIfSafe)
    } catch {
      throw CustomPetImageError.unreadableImage
    }
    guard data.count <= CustomPetImageLimits.maximumFileBytes else {
      throw CustomPetImageError.fileTooLarge
    }
    guard CustomPetImageFormat(sniffing: data) != nil else {
      throw CustomPetImageError.unsupportedFormat
    }
    do {
      return try processor.normalizedPNG(
        from: data, maximumPixelEdge: CustomPetImageLimits.maximumPixelEdge)
    } catch let error as CustomPetImageError {
      throw error
    } catch {
      throw CustomPetImageError.unreadableImage
    }
  }
}
