import AppKit
import SwiftUI
import Testing
import UtterCore

/// HUD の左のペットを置いたときの、実際のレイアウトの大きさ（#320）。
///
/// パネルの大きさは `NSHostingView.fittingSize` で決まるため、`HUDPet.panelSize(hud:)` と食い違わないことを確かめる
@MainActor
struct HUDContainerLayoutTests {
  private static func presentations() throws -> [HUDPresentation] {
    let recording = try #require(HUDPresentation(HUDContent(status: .recording, notices: [])))
    let recordingWithNotice = try #require(
      HUDPresentation(HUDContent(status: .recording, notices: [.maxRecordingDurationReached])))
    let completed = try #require(
      HUDPresentation(
        HUDContent(
          status: nil, notices: [], insertion: HUDInsertion(appName: "メモ", isConfirmed: true))))
    let failed = try #require(
      HUDPresentation(
        HUDContent(status: .failed(.recognition), notices: [.speechRecognitionNotConfigured])))
    return [recording, recordingWithNotice, completed, failed]
  }

  private func fittingSize(_ view: some View) -> CGSize {
    NSHostingView(rootView: view).fittingSize
  }

  @Test("ペットを置いたパネルの大きさは panelSize(hud:) と一致する", arguments: PetSize.allCases)
  func layoutMatchesPanelSize(size: PetSize) throws {
    let pet = HUDPet(kind: .cat, size: size)
    for style in HUDStyle.allCases {
      for presentation in try Self.presentations() {
        let hud = fittingSize(HUDView(presentation: presentation, style: style))
        let panel = fittingSize(
          HUDContainerView(
            presentation: presentation, appearance: HUDAppearance(style: style, pet: pet)))
        let expected = pet.panelSize(hud: hud)
        #expect(
          abs(panel.width - expected.width) < 0.5, "\(size) \(style) \(presentation.indicator)")
        #expect(
          abs(panel.height - expected.height) < 0.5, "\(size) \(style) \(presentation.indicator)")
      }
    }
  }

  @Test("ペットがないときは HUD だけの大きさ（今の HUD と同じ）")
  func noPetMatchesHUD() throws {
    for presentation in try Self.presentations() {
      let hud = fittingSize(HUDView(presentation: presentation, style: .compact))
      let panel = fittingSize(
        HUDContainerView(presentation: presentation, appearance: HUDAppearance()))
      #expect(panel == hud)
    }
  }

  @Test("パネルに載せる入れ物は、中身の大きさを返す（0 だとパネルが更新のたびにずれて画面の外へ出る）")
  func hostingViewReportsContentSize() throws {
    for style in HUDStyle.allCases {
      for presentation in try Self.presentations() {
        let view = HUDContainerView(
          presentation: presentation, appearance: HUDAppearance(style: style, pet: nil))
        let hostingView = HUDContainerView.makeHostingView(rootView: view)

        #expect(hostingView.fittingSize.width > 1, "\(style) \(presentation.indicator)")
        #expect(hostingView.fittingSize == fittingSize(view), "\(style) \(presentation.indicator)")
      }
    }
  }

  @Test("入れ物の中身を差し替えた直後も、差し替えた後の大きさを返す（隠した後の表示・内容の更新）")
  func hostingViewFollowsRootView() throws {
    let presentations = try Self.presentations()
    let recording = HUDContainerView(presentation: presentations[0], appearance: HUDAppearance())
    let failed = HUDContainerView(presentation: presentations[3], appearance: HUDAppearance())
    let hidden = HUDContainerView(
      presentation: presentations[0], appearance: HUDAppearance(), isShown: false)
    let hostingView = HUDContainerView.makeHostingView(rootView: recording)
    let recordingSize = hostingView.fittingSize

    hostingView.rootView = hidden
    #expect(hostingView.fittingSize == CGSize(width: 1, height: 1))
    hostingView.rootView = failed
    #expect(hostingView.fittingSize == fittingSize(failed))
    hostingView.rootView = recording
    #expect(hostingView.fittingSize == recordingSize)
  }
}
