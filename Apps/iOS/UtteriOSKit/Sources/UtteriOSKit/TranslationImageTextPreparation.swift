import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 画像を翻訳（iTRN-11）の文字認識を、最初の画像を受け取る前に準備しておく。
///
/// OS の文字認識は、日本語・英語のそれぞれで、最初に読むときのモデルの準備に10秒あまりかかることがある。
/// 準備は OS がアプリごとに保存するが、間を空けると消えることがある。そのため、アプリか OS が入れ替わった後の最初の起動と、
/// 翻訳の画面を開いたとき（前の準備から1日たっていれば）に、小さな見本の画像を裏で読む。
/// 起動のたび・開くたびには読まない（準備が済んでいても、読むと待機中のメモリが30MBほど増えたままになるため）
@MainActor
public final class TranslationImageTextPreparation {
  /// 読む見本。言語ごとにモデルが違うため、`VisionImageTextReader` が読む言語を1つずつ入れる
  static let samples = ["本日の会議", "The meeting starts"]
  static let environmentKey = "translationImageTextPreparedFor"
  static let dateKey = "translationImageTextPreparedAt"
  /// 翻訳の画面を開いたときに準備し直すまでの間隔
  static let interval: TimeInterval = 24 * 60 * 60

  private let reader: any TranslationImageTextReading
  private let defaults: UserDefaults
  private let environment: String
  private let now: () -> Date
  /// 準備の途中か。起動時の準備の間に翻訳の画面を開いても、重ねて読まない
  private var isPreparing = false

  /// - Parameter environment: 準備をやり直すかを見分ける、アプリと OS の版
  public init(
    reader: any TranslationImageTextReading, defaults: UserDefaults = .standard,
    environment: String = TranslationImageTextPreparation.currentEnvironment(),
    now: @escaping () -> Date = { Date() }
  ) {
    self.reader = reader
    self.defaults = defaults
    self.environment = environment
    self.now = now
  }

  /// 起動時の準備。アプリか OS が、前に準備したときと同じなら何もしない
  /// - Returns: この呼び出しで準備を終えたか
  @discardableResult
  public func prepareAtLaunch() async -> Bool {
    guard isForNewEnvironment else { return false }
    return await prepare()
  }

  /// 翻訳の画面を開いたときの準備。前の準備から1日たっていなければ何もしない
  /// - Returns: この呼び出しで準備を終えたか
  @discardableResult
  public func prepareOnOpen() async -> Bool {
    guard isForNewEnvironment || isOutdated else { return false }
    return await prepare()
  }

  private var isForNewEnvironment: Bool {
    defaults.string(forKey: Self.environmentKey) != environment
  }

  /// 時計を戻して前の準備が先の日時になったときも、準備し直す
  private var isOutdated: Bool {
    guard let prepared = defaults.object(forKey: Self.dateKey) as? Date else { return true }
    return !(0..<Self.interval).contains(now().timeIntervalSince(prepared))
  }

  /// すべて読めたときだけ済んだと記録し、読めなければ次の機会にやり直す
  private func prepare() async -> Bool {
    guard !isPreparing else { return false }
    isPreparing = true
    defer { isPreparing = false }
    for sample in Self.samples {
      guard let image = Self.image(of: sample),
        let lines = try? await reader.readLines(in: image), !lines.isEmpty
      else { return false }
    }
    defaults.set(environment, forKey: Self.environmentKey)
    defaults.set(now(), forKey: Self.dateKey)
    return true
  }

  /// OS のビルドと、アプリの実行ファイルの更新日時。版番号を変えずに作り直したアプリも見分ける
  public nonisolated static func currentEnvironment() -> String {
    let modified = Bundle.main.executableURL
      .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]) }?
      .contentModificationDate?.timeIntervalSince1970
    let app = modified.map { String(Int($0)) } ?? "unknown"
    return "\(ProcessInfo.processInfo.operatingSystemVersionString)|\(app)"
  }

  /// 白地に黒で見本の文を書いた PNG
  static func image(of text: String) -> Data? {
    let size = CGSize(width: 480, height: 80)
    guard
      let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let font = CTFontCreateUIFontForLanguage(.system, 32, nil)
    else { return nil }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(origin: .zero, size: size))
    // 文字の色は指定しない（Core Text の既定は黒）
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    context.textPosition = CGPoint(x: 16, y: 26)
    CTLineDraw(line, context)
    let data = NSMutableData()
    guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithData(
        data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
  }
}
