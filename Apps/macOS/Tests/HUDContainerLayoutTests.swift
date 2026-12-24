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

  @Test("ペットを置いたパネルの大きさは、置く場所ごとに panelSize(hud:placement:) と一致する", arguments: PetSize.allCases)
  func layoutMatchesPanelSize(size: PetSize) throws {
    let pet = HUDPet(kind: .cat, size: size)
    for placement in HUDPlacement.allCases {
      for presentation in try Self.presentations() {
        let hud = fittingSize(HUDView(presentation: presentation))
        let panel = fittingSize(
          HUDContainerView(
            presentation: presentation,
            appearance: HUDAppearance(placement: placement, pet: pet)))
        let expected = pet.panelSize(hud: hud, placement: placement)
        let label = "\(size) \(placement) \(presentation.indicator)"
        #expect(abs(panel.width - expected.width) < 0.5, "\(label)")
        #expect(abs(panel.height - expected.height) < 0.5, "\(label)")
      }
    }
  }

  @Test("REC-03: キャンセルのボタンの枠は、ペットや送信先の有無によらず、カプセルの右端の縦の中央になる")
  func reportsCancelButtonFrame() throws {
    for pet in [nil, HUDPet(kind: .cat, size: .medium)] {
      for info in [HUDSessionInfo(), HUDSessionInfo(refinementDestination: .claude)] {
        let presentation = try #require(
          HUDPresentation(HUDContent(status: .refining, notices: []), info: info))
        var reported: CGRect?
        let view = HUDContainerView(
          presentation: presentation, appearance: HUDAppearance(placement: .top, pet: pet),
          onCancelFrameChange: { reported = $0 })
        let hostingView = HUDContainerView.makeHostingView(rootView: view)
        let window = NSWindow(
          contentRect: CGRect(origin: .zero, size: hostingView.fittingSize), styleMask: .borderless,
          backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()

        let hud = fittingSize(HUDView(presentation: presentation))
        let inset = pet == nil ? 0 : HUDPet.shadowInset
        let trailing = pet?.trailingWidth(placement: .top) ?? 0
        let frame = try #require(reported)
        #expect(frame.size == CGSize(width: 22, height: 22))
        #expect(abs(frame.maxX - (hostingView.fittingSize.width - inset - trailing - 16)) < 1)
        #expect(abs(frame.midY - (inset + hud.height / 2)) < 1)
      }
    }
  }

  @Test("ペットがないときは HUD だけの大きさ（今の HUD と同じ）")
  func noPetMatchesHUD() throws {
    for presentation in try Self.presentations() {
      let hud = fittingSize(HUDView(presentation: presentation))
      let panel = fittingSize(
        HUDContainerView(presentation: presentation, appearance: HUDAppearance()))
      #expect(panel == hud)
    }
  }

  /// 本番と同じ入れ物で測る。`sizingOptions` を空にすると 0×0 になるのは macOS 27.2.1 で確かめた挙動で、
  /// それより前の OS（CI の macos-26）でこのテストが回帰を捕まえるかは確かめていない
  @Test("パネルに載せる入れ物は、中身の大きさを返す（0 だとパネルが更新のたびにずれて画面の外へ出る）")
  func hostingViewReportsContentSize() throws {
    for pet in [nil, HUDPet(kind: .cat, size: .medium)] {
      for presentation in try Self.presentations() {
        let view = HUDContainerView(
          presentation: presentation, appearance: HUDAppearance(pet: pet))
        let hostingView = HUDContainerView.makeHostingView(rootView: view)

        #expect(hostingView.fittingSize.width > 1, "\(presentation.indicator)")
        #expect(hostingView.fittingSize == fittingSize(view), "\(presentation.indicator)")
      }
    }
  }

  @Test("入れ物の中身を差し替えた直後も、差し替えた後の大きさを返す（隠した後の表示・内容の更新）")
  func hostingViewFollowsRootView() throws {
    let presentations = try Self.presentations()
    let appearance = HUDAppearance(pet: nil)
    let recording = HUDContainerView(presentation: presentations[0], appearance: appearance)
    let failed = HUDContainerView(presentation: presentations[3], appearance: appearance)
    let hidden = HUDContainerView(
      presentation: presentations[0], appearance: appearance, isShown: false)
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
