import AVFoundation
import UtterText

/// 訳案の読み上げ（#443）。端末の中の音声合成だけを使い、外部へ送信しない。
///
/// 本番は `SystemTranslationSpeaker`（AVSpeechSynthesizer）、テストは Stub を使う。読み上げる文字列はログに出さない。
@MainActor
protocol TranslationSpeaking: AnyObject {
  /// その言語で読み上げられる声が端末にあるか。なければ読み上げのボタンを出さない
  func canSpeak(_ language: TextLanguage) -> Bool
  /// 読み上げる。読み上げている途中なら先に止める。最後まで読んだときだけ `onFinish` を呼ぶ（`stop()` で止めたときは呼ばない）
  func speak(_ text: String, in language: TextLanguage, onFinish: @escaping @MainActor () -> Void)
  /// 読み上げを止める。読み上げていなければ何もしない
  func stop()
}

/// AVSpeechSynthesizer で読み上げる（端末の中で合成する。#443）
@MainActor
final class SystemTranslationSpeaker: NSObject, TranslationSpeaking, AVSpeechSynthesizerDelegate {
  private let synthesizer = AVSpeechSynthesizer()
  /// 読み上げている文。読み終えた通知が今の文のものかを見分ける
  private var current: (utterance: AVSpeechUtterance, onFinish: @MainActor () -> Void)?

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  func canSpeak(_ language: TextLanguage) -> Bool {
    Self.voice(for: language) != nil
  }

  func speak(
    _ text: String, in language: TextLanguage, onFinish: @escaping @MainActor () -> Void
  ) {
    stop()
    guard let voice = Self.voice(for: language) else { return }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    current = (utterance, onFinish)
    synthesizer.speak(utterance)
  }

  func stop() {
    current = nil
    if synthesizer.isSpeaking {
      synthesizer.stopSpeaking(at: .immediate)
    }
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    let finished = ObjectIdentifier(utterance)
    Task { @MainActor [weak self] in
      self?.didFinish(finished)
    }
  }

  private func didFinish(_ finished: ObjectIdentifier) {
    guard let current, ObjectIdentifier(current.utterance) == finished else { return }
    self.current = nil
    current.onFinish()
  }

  /// その言語の声。同じ言語の声が複数あれば品質の高いものを選ぶ
  private static func voice(for language: TextLanguage) -> AVSpeechSynthesisVoice? {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { matches(voiceLanguage: $0.language, for: language) }
      .max { $0.quality.rawValue < $1.quality.rawValue }
  }

  /// 声の言語（BCP 47。例 `ja-JP`・`zh-CN`）が訳す先の言語に合うか。
  /// 簡体字は中国本土・シンガポール、繁体字は台湾・香港の声を使う
  nonisolated static func matches(voiceLanguage: String, for language: TextLanguage) -> Bool {
    let regions: [String] =
      switch language.rawValue {
      case "zh-Hans": ["zh-CN", "zh-SG"]
      case "zh-Hant": ["zh-TW", "zh-HK"]
      default: [language.rawValue]
      }
    return regions.contains { voiceLanguage == $0 || voiceLanguage.hasPrefix($0 + "-") }
  }
}
