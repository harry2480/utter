import PhotosUI
import SwiftUI
import UIKit
import UtteriOSKit
import Vision

/// 画像を翻訳（iTRN-11）で、画像の中の文字を端末の中の Vision で読み取る。画像そのものは外へ送らない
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

/// 「撮影する」のカメラ。押したときだけ OS がカメラの許可を求める。撮った写真は保存せず、読み取りにだけ使う
struct TranslationCameraPicker: UIViewControllerRepresentable {
  let onImage: (Data) -> Void
  @Environment(\.dismiss) private var dismiss

  static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate
  {
    let parent: TranslationCameraPicker

    init(_ parent: TranslationCameraPicker) { self.parent = parent }

    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      if let image = info[.originalImage] as? UIImage,
        let data = image.jpegData(compressionQuality: 0.9)
      {
        parent.onImage(data)
      }
      parent.dismiss()
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      parent.dismiss()
    }
  }
}

/// クリップボードの画像を取り出す（「貼り付け」。押したときだけ読む）。画像がなければ `nil`
@MainActor
enum TranslationPastedImage {
  static func data() -> Data? {
    guard UIPasteboard.general.hasImages, let image = UIPasteboard.general.image else { return nil }
    return image.pngData()
  }
}
