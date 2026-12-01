import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Synchronization
import UtterCore

/// 自作のペットの画像を読む（#333）。本番は `CustomPetImageStore`、テストは Stub
protocol CustomPetImageReading: Sendable {
  /// その状態の画像（PNG）。状態別の画像がなければ待機の画像、どちらもなければ nil
  func imageData(for id: CustomPetID, mood: PetMood) -> Data?
}

extension CustomPetImageStore: CustomPetImageReading {}

/// 自作のペットの画像を、状態ごとに一度だけ読んで持っておく（#333）。
///
/// ペットは状態が変わるたびに描き直すため、そのたびにファイルを読まないようにする。読めなかったことも覚えておき、
/// 組み込みのペットで描く。ファイル名・パスはログにもエラーにも出さない
final class CustomPetImageCache: Sendable {
  private struct Key: Hashable {
    let id: CustomPetID
    let mood: PetMood
  }

  private let reader: (any CustomPetImageReading)?
  /// 読んだ結果。読めなかったときは `.some(nil)`
  private let images = Mutex<[Key: CGImage?]>([:])

  /// - Parameter reader: 画像の読み先。`nil` なら自作のペットはいつも組み込みのペットで描く（保存先を用意できなかったとき）
  init(reader: (any CustomPetImageReading)?) {
    self.reader = reader
  }

  /// アプリの保存先（`~/Library/Application Support/utter/Pets`）から読む
  static let standard = CustomPetImageCache(
    reader: try? CustomPetImageStore.standard(processor: ImageIOPetImageProcessor()))

  /// その状態の画像。読めなければ nil
  func image(for id: CustomPetID, mood: PetMood) -> CGImage? {
    let key = Key(id: id, mood: mood)
    if let cached = images.withLock({ $0[key] }) {
      return cached
    }
    let image = reader?.imageData(for: id, mood: mood).flatMap(Self.decode)
    images.withLock { $0[key] = image }
    return image
  }

  /// 削除したペットなどの読んだ結果を捨てる（#323）
  func invalidate(_ id: CustomPetID) {
    images.withLock { cache in
      cache = cache.filter { $0.key.id != id }
    }
  }

  private static func decode(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
  }
}

/// ペットの描き方（#333）。自作のペットの画像が読めればその画像、読めなければ組み込みのペット
enum PetArtwork: Equatable {
  case figure(PetKind)
  case image(CGImage)

  /// - Parameters:
  ///   - kind: 組み込みのペット。自作のペットの画像が読めないときもこれで描く（自作のペットの識別子なら既定のねこ）
  ///   - custom: 自作のペット。組み込みのペットなら nil
  static func resolve(
    kind: PetKind, custom: CustomPetID?, mood: PetMood, cache: CustomPetImageCache
  ) -> PetArtwork {
    guard let custom, let image = cache.image(for: custom, mood: mood) else { return .figure(kind) }
    return .image(image)
  }
}

extension EnvironmentValues {
  /// ペットの絵で使う、自作のペットの画像の読み先（#333）。テストやプレビューで差し替える
  @Entry var customPetImages: CustomPetImageCache = .standard
}
