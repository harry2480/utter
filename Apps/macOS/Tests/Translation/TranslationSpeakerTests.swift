import Testing
import UtterText

/// 読み上げの声の選び方（#443）
struct TranslationSpeakerTests {
  @Test(
    "#443: 声の言語と訳す先の言語を、地域の違いを許して合わせる",
    arguments: [
      ("ja-JP", "ja", true),
      ("en-US", "en", true),
      ("en-GB", "en", true),
      ("es-MX", "es", true),
      ("zh-CN", "zh-Hans", true),
      ("zh-TW", "zh-Hans", false),
      ("zh-TW", "zh-Hant", true),
      ("zh-HK", "zh-Hant", true),
      ("zh-CN", "zh-Hant", false),
      ("ko-KR", "ja", false),
      ("eng-US", "en", false),
    ])
  func matchesVoiceLanguage(voice: String, target: String, expected: Bool) {
    #expect(
      SystemTranslationSpeaker.matches(voiceLanguage: voice, for: TextLanguage(rawValue: target))
        == expected)
  }
}
