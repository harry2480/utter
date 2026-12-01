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

/// 自作のペットの画像を、ペットごとに一度だけ読んで持っておく（#333）。
///
/// ペットは状態が変わるたびに描き直すため、そのたびにファイルを読まないようにする。
/// 全部の状態を一度に読むため、同じペットが状態によって自作の画像と組み込みのペットに入れ替わることはない。
/// 状態別の画像がない・読めない状態は待機の画像、待機の画像が読めなければそのペットはまるごと組み込みのペットで描く。
/// 読めなかったことも覚える（取り込み直すと識別子が変わるので、古い結果は使われない）。ファイル名・パスはログにもエラーにも出さない
final class CustomPetImageCache: Sendable {
  private let reader: (any CustomPetImageReading)?
  /// 読んだ結果。待機の画像が読めなかったペットは `.some(nil)`
  private let pets = Mutex<[CustomPetID: [PetMood: CGImage]?]>([:])

  /// - Parameter reader: 画像の読み先。`nil` なら自作のペットはいつも組み込みのペットで描く（保存先を用意できなかったとき）
  init(reader: (any CustomPetImageReading)?) {
    self.reader = reader
  }

  /// アプリの保存先（`~/Library/Application Support/utter/Pets`）から読む。削除（#323）では `invalidate(_:)` を呼ぶ
  static let standard = CustomPetImageCache(
    reader: try? CustomPetImageStore.standard(processor: ImageIOPetImageProcessor()))

  /// その状態の画像。読めなければ nil
  func image(for id: CustomPetID, mood: PetMood) -> CGImage? {
    if let cached = pets.withLock({ $0[id] }) {
      return cached?[mood]
    }
    let images = load(id)
    pets.withLock { $0[id] = images }
    return images?[mood]
  }

  /// 削除したペットの読んだ結果を捨てる（#323 の削除から呼ぶ）。ほかのペットの結果は残す
  func invalidate(_ id: CustomPetID) {
    _ = pets.withLock { $0.removeValue(forKey: id) }
  }

  /// 全部の状態の画像を読む。待機の画像が読めなければ nil
  private func load(_ id: CustomPetID) -> [PetMood: CGImage]? {
    guard let reader, let idle = reader.imageData(for: id, mood: .idle).flatMap(Self.decode)
    else { return nil }
    var images: [PetMood: CGImage] = [.idle: idle]
    for mood in PetMood.allCases where mood != .idle {
      images[mood] = reader.imageData(for: id, mood: mood).flatMap(Self.decode) ?? idle
    }
    return images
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
