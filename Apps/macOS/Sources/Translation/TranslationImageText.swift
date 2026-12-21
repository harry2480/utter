import AppKit
import Foundation
import UniformTypeIdentifiers
import Vision

/// 画像を翻訳（TRN-14）で、画像の中の文字を Mac の中で読み取る。画像そのものは外へ送らない（読み取った文字だけを入力欄に入れて訳す）
protocol TranslationImageTextReading: Sendable {
  /// 画像の中の文字を、読む順に1行ずつ返す。読めない画像なら投げる
  func readLines(in data: Data) async throws -> [String]
}

/// Vision（端末の中の文字認識）で読み取る
struct VisionImageTextReader: TranslationImageTextReading {
  func readLines(in data: Data) async throws -> [String] {
    var request = RecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.automaticallyDetectsLanguage = true
    request.recognitionLanguages = [
      Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US"),
    ]
    let observations = try await request.perform(on: data)
    return observations.compactMap { $0.topCandidates(1).first?.string }
  }
}

/// 画像を翻訳で受け取った画像（貼り付け・ドラッグ & ドロップ・ファイルを選ぶ）
enum TranslationImageInput: Equatable, Sendable {
  case image(Data)
  /// まだ読み込んでいない画像のファイル。読み込みは `loaded()` で UI の外で行う
  case file(URL)
  /// クリップボードの TIFF。PNG に直すのは `loaded()` で UI の外で行う
  case tiff(Data)
  /// 大きすぎて読まない
  case tooLarge
  /// 画像のはずが読み込めなかった（消したファイル・壊れた画像など）
  case unreadable

  /// 読み込む画像の大きさの上限
  static let maxBytes = 30 * 1024 * 1024

  /// 貼り付け・ドロップの中身から画像を取り出す。画像のファイル・画像の中身がなければ `nil`（文字の貼り付けは入力欄に任せる）。
  /// ファイルの読み込みと TIFF の変換はここでは行わない（`loaded()` で UI の外で行う）
  @MainActor
  static func from(_ pasteboard: NSPasteboard) -> TranslationImageInput? {
    // Finder で画像をコピーするとファイル名の文字も載るため、画像のファイルは文字より先に見る
    if let urls = pasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      let url = urls.first(where: isImageFile)
    {
      return .file(url)
    }
    // 文字も載っている（ブラウザの文と画像を一緒にコピーしたなど）ときは、文字の貼り付けを優先する
    if pasteboard.string(forType: .string) != nil { return nil }
    if let data = pasteboard.data(forType: .png) { return sized(data) }
    if let data = pasteboard.data(forType: .tiff) { return .tiff(data) }
    return nil
  }

  /// 画像のファイルを読む。画像のファイルでなければ `nil`。メインスレッドで呼ばない（`loaded()` から呼ぶ）
  static func from(fileURL url: URL) -> TranslationImageInput? {
    guard isImageFile(url) else { return nil }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    if size > maxBytes { return .tooLarge }
    guard let data = try? Data(contentsOf: url) else { return .unreadable }
    return sized(data)
  }

  /// 読み取りに渡せる形にする（ファイルを読み込む・TIFF を PNG に直す）。時間がかかるため UI の外で呼ぶ
  func loaded() -> TranslationImageInput {
    switch self {
    case .file(let url):
      return Self.from(fileURL: url) ?? .unreadable
    case .tiff(let data):
      // TIFF は圧縮していないことが多く、ふつうの画面の画像でも上限を超えるため、PNG に直してから大きさを比べる
      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
      return Self.sized(png ?? data)
    case .image, .tooLarge, .unreadable:
      return self
    }
  }

  private static func sized(_ data: Data) -> TranslationImageInput {
    data.count > maxBytes ? .tooLarge : .image(data)
  }

  /// 読み取った文字を、入力欄の文の後ろに改行をはさんで足す。打ってある文（先頭の字下げなど）はそのまま残す
  static func appending(_ text: String, to draft: String) -> String {
    if draft.allSatisfy(\.isWhitespace) { return text }
    return draft + (draft.hasSuffix("\n") ? "" : "\n") + text
  }

  /// 読み取った文字をそのまま訳すか。打ちかけの文があるとき（まとめて送らない）・会話の入力のとき（何枚も入れる）・
  /// 長すぎるとき・訳している途中は、足すだけにして、確かめてから送れるようにする
  static func translatesRightAway(
    previousDraft: String, text: String, isTranslateMode: Bool, isConversation: Bool,
    isTranslating: Bool, maxCharacters: Int
  ) -> Bool {
    isTranslateMode && !isConversation && !isTranslating
      && previousDraft.allSatisfy(\.isWhitespace)
      && text.trimmingCharacters(in: .whitespacesAndNewlines).count <= maxCharacters
  }

  static func isImageFile(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    let type =
      (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
      ?? UTType(filenameExtension: url.pathExtension)
    return type?.conforms(to: .image) == true
  }
}

/// 画像を翻訳で、画像から文字を読み取れなかった理由
enum TranslationImageReadProblem: Equatable, Sendable {
  case tooLarge
  case unreadable
  case noText

  var message: String {
    switch self {
    case .tooLarge: "画像が大きすぎます（30 MB まで）。"
    case .unreadable: "画像を読み込めませんでした。"
    case .noText: "画像から文字を読み取れませんでした。"
    }
  }
}

/// 画像から文字を読み取っている状態
enum TranslationImageReadState: Equatable, Sendable {
  case idle
  case reading
  case problem(TranslationImageReadProblem)
}
