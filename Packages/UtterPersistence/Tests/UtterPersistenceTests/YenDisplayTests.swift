import Foundation
import Testing

@testable import UtterPersistence

/// 円での表示（#298）
struct YenDisplayTests {
  @Test("オンでレートを設定したときだけ作り、ドルを円に丸めて出す。ドル以外は換算しない")
  func converts() throws {
    var settings = AppSettings()
    #expect(YenDisplay(settings: settings) == nil)
    settings.yenPerDollar = 150
    #expect(YenDisplay(settings: settings) == nil)
    settings.yenDisplayEnabled = true
    let display = try #require(YenDisplay(settings: settings))
    // 円の記号は端末の書式（半角・全角）によるため、数と前置きだけを比べる
    let text = try #require(display.text(for: Decimal(string: "0.42")!, currencyCode: "USD"))
    #expect(text.hasPrefix("約 "))
    #expect(text.hasSuffix("63"))
    #expect(display.text(for: 100, currencyCode: "JPY") == nil)
    #expect(display.rateText == "1 ドル = 150 円で計算")
  }

  @Test("レートは丸めずに保存して読み直せる。0 以下は未設定として読む")
  func persistsRate() throws {
    let settings = AppSettings(
      yenDisplayEnabled: true, yenPerDollar: Decimal(string: "151.25"))
    let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded.yenPerDollar == Decimal(string: "151.25"))
    #expect(decoded.yenDisplayEnabled)
    #expect(AppSettings(yenPerDollar: 0).yenPerDollar == nil)
    #expect(AppSettings(customInstruction: "句点").customInstruction == "句点")
  }
}
