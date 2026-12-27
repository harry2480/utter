import Testing
import UtterPersistence
import UtterSpeech

@Suite("設定の保持モードから STT Worker へ送る方針を作る（6章）")
struct ModelRetentionSettingsTests {
  @Test("高速モードは許可があるときだけ高速モードとして扱う")
  func performanceNeedsPermission() throws {
    var settings = AppSettings()
    settings.modelRetentionMode = .performance
    settings.performanceRetentionAllowed = false
    let withoutPermission = try #require(ModelRetentionPolicy.fromSettings(settings))
    #expect(withoutPermission.effectiveMode == .balanced)

    settings.performanceRetentionAllowed = true
    let withPermission = try #require(ModelRetentionPolicy.fromSettings(settings))
    #expect(withPermission.effectiveMode == .performance)
  }
}
