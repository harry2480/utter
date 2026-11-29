import Testing

@testable import UtterCore

@Suite("HUD の波形（#310）")
struct HUDWaveformTests {
  @Test("履歴が足りない間は左を最小の高さで埋め、新しい音量を右に並べる")
  func padsOlderSide() {
    let waveform = HUDWaveform(levels: [0, 1], barCount: 4)
    #expect(
      waveform.heights == [
        HUDWaveform.minimumHeight, HUDWaveform.minimumHeight, HUDWaveform.minimumHeight, 1,
      ])
  }

  @Test("履歴が多ければ新しい側だけを残し、本数は変わらない")
  func keepsNewest() {
    let levels: [Float] = [1, 1, 0, 0.5]
    let waveform = HUDWaveform(levels: levels, barCount: 2)
    #expect(waveform.heights.count == 2)
    #expect(waveform.heights[0] == HUDWaveform.minimumHeight)
    #expect(
      waveform.heights[1] == HUDWaveform.minimumHeight + (1 - HUDWaveform.minimumHeight) * 0.5)
  }

  @Test("範囲外の音量は 0〜1 に丸め、空の履歴でも既定の本数を返す")
  func clampsAndDefaults() {
    #expect(HUDWaveform(levels: [-1, 2], barCount: 2).heights == [HUDWaveform.minimumHeight, 1])
    let empty = HUDWaveform(levels: [])
    #expect(empty.heights.count == HUDWaveform.barCount)
    #expect(empty.heights.allSatisfy { $0 == HUDWaveform.minimumHeight })
    #expect(HUDWaveform(levels: [1], barCount: 0).heights == [1])
  }

  @Test("有限でない音量は 0 として扱う")
  func nonFiniteIsSilent() {
    let waveform = HUDWaveform(levels: [.nan, .infinity, -.infinity], barCount: 3)
    #expect(waveform.heights == Array(repeating: HUDWaveform.minimumHeight, count: 3))
  }

  @Test("既定の容量いっぱいの履歴では、新しい 40 件を並べる")
  func fullHistoryKeepsNewestBars() throws {
    var history = AudioLevelHistory()
    for index in 0..<AudioLevelHistory.defaultCapacity {
      history.append(Float(index) / Float(AudioLevelHistory.defaultCapacity))
    }
    let presentation = try #require(
      HUDPresentation(
        HUDContent(status: .recording, notices: []), info: HUDSessionInfo(levelHistory: history)))
    let expected = HUDWaveform(
      levels: Array(history.levels.suffix(HUDWaveform.barCount)), barCount: HUDWaveform.barCount)
    #expect(presentation.waveform == expected)
    #expect(
      presentation.waveform?.heights.last
        == HUDWaveform(levels: [history.levels.last!], barCount: 1).heights[0])
  }

  @Test("波形は録音中だけ持つ")
  func onlyWhileRecording() throws {
    var history = AudioLevelHistory()
    history.append(0.5)
    let info = HUDSessionInfo(levelHistory: history)
    let recording = try #require(
      HUDPresentation(HUDContent(status: .recording, notices: []), info: info))
    #expect(recording.waveform?.heights.count == HUDWaveform.barCount)
    #expect(
      recording.waveform?.heights.last == HUDWaveform.minimumHeight
        + (1 - HUDWaveform.minimumHeight) * 0.5)
    let recognizing = try #require(
      HUDPresentation(HUDContent(status: .recognizing, notices: []), info: info))
    #expect(recognizing.waveform == nil)
    let noticeOnly = try #require(
      HUDPresentation(
        HUDContent(status: nil, notices: [.recordingSuppressed(.secureField)]), info: info))
    #expect(noticeOnly.waveform == nil)
  }
}
