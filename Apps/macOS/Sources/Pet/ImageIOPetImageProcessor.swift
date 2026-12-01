import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO で画像を縮小して PNG にする（#322）。
///
/// 写真の向き（EXIF の Orientation）は縮小のときに反映し、保存する PNG には付加情報（位置情報など）を書かない
struct ImageIOPetImageProcessor: CustomPetImageProcessing {
  /// 元の画像の画素数の上限。テストでは小さくして確かめる
  var maximumSourcePixels = CustomPetImageLimits.maximumSourcePixels

  func normalizedPNG(from data: Data, maximumPixelEdge: Int) throws -> Data {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0
    else { throw CustomPetImageError.unreadableImage }
    // 展開する前に画素数で断る（ファイルが小さくても縦横が大きい画像で、メモリを使い切らないように）
    let pixels = width.multipliedReportingOverflow(by: height)
    guard !pixels.overflow, pixels.partialValue <= maximumSourcePixels else {
      throw CustomPetImageError.fileTooLarge
    }

    // 小さい画像は拡大しない
    let edge = min(max(width, height), maximumPixelEdge)
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: edge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { throw CustomPetImageError.unreadableImage }

    let output = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        output, UTType.png.identifier as CFString, 1, nil)
    else { throw CustomPetImageError.saveFailed }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CustomPetImageError.saveFailed }
    return output as Data
  }
}
