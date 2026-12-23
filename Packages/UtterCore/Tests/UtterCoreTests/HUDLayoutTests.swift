import Testing

@testable import UtterCore

@Suite("コンパクトな HUD の形と記号（#327）")
struct HUDLayoutTests {
  private func presentation(
    _ status: HUDStatus?, notices: [HUDNotice] = [], insertion: HUDInsertion? = nil,
    info: HUDSessionInfo = HUDSessionInfo()
  ) throws -> HUDPresentation {
    try #require(
      HUDPresentation(
        HUDContent(status: status, notices: notices, insertion: insertion), info: info))
  }

  @Test("録音中はマイクのカプセル")
  func recording() throws {
    let layout = try presentation(.recording).layout
    #expect(layout.shape == .capsule)
    #expect(layout.symbol == .microphone)
    // 録音中の通知（上限の通知など）もカプセルの下の枠に出し、カードにしない
    #expect(
      try presentation(.recording, notices: [.maxRecordingDurationReached]).layout.shape == .capsule
    )
  }

  @Test("認識中・整形中・挿入中は、通知がなければスピナーのカプセル", arguments: [HUDStatus.recognizing, .refining, .inserting])
  func processing(status: HUDStatus) throws {
    let layout = try presentation(status).layout
    #expect(layout.shape == .capsule)
    #expect(layout.symbol == .spinner)
    #expect(!layout.showsDestination)
  }

  @Test("クラウドへ送る整形中だけ送信先を出す")
  func destination() throws {
    let info = HUDSessionInfo(refinementDestination: .claude)
    #expect(try presentation(.refining, info: info).layout.showsDestination)
    #expect(try !presentation(.inserting, info: info).layout.showsDestination)
    // クラウド STT の認識中も出す
    let cloud = HUDSessionInfo(
      details: HUDSessionDetails(
        refinement: HUDRefinementSummary(mode: .raw, style: nil), appName: nil,
        speechRecognition: .cloud))
    #expect(try presentation(.recognizing, info: cloud).layout.showsDestination)
    // 通知が重なったカードでも出す
    let card = try presentation(.refining, notices: [.maxRecordingDurationReached], info: info)
      .layout
    #expect(card.shape == .card)
    #expect(card.showsDestination)
  }

  @Test("REC-03: キャンセルのボタンは認識中・整形中だけ出し、録音中・挿入中・失敗・通知だけの表示では出さない")
  func canCancel() throws {
    #expect(try presentation(.recognizing).canCancel)
    #expect(try presentation(.refining).canCancel)
    // 通知が重なったカードでも出す
    #expect(try presentation(.refining, notices: [.maxRecordingDurationReached]).canCancel)
    #expect(try !presentation(.recording).canCancel)
    #expect(try !presentation(.inserting).canCancel)
    #expect(try !presentation(.failed(.recognition)).canCancel)
    #expect(try !presentation(nil, notices: [.maxRecordingDurationReached]).canCancel)
  }

  @Test("処理中に整形の退避などの通知が重なったら、理由を出すカードにする")
  func processingWithNotice() throws {
    let layout = try presentation(.recognizing, notices: [.maxRecordingDurationReached]).layout
    #expect(layout.shape == .card)
    #expect(layout.symbol == .spinner)
  }

  @Test("入力完了は、通知がなければチェックのカプセル、通知が重なればカード")
  func completed() throws {
    let insertion = HUDInsertion(appName: "Slack", isConfirmed: true)
    let plain = try presentation(nil, insertion: insertion).layout
    #expect(plain.shape == .capsule)
    #expect(plain.symbol == .checkmark)
    let withNotice = try presentation(
      nil, notices: [.maxRecordingDurationReached], insertion: insertion
    ).layout
    #expect(withNotice.shape == .card)
    #expect(withNotice.symbol == .checkmark)
  }

  @Test("失敗と、通知だけを残している間はカード")
  func failureAndNotice() throws {
    let failure = try presentation(
      .failed(.recognition), notices: [.speechRecognitionNotConfigured]
    ).layout
    #expect(failure.shape == .card)
    #expect(failure.symbol == .warning)
    for stage in [SessionFailure.recording, .refinement, .insertion] {
      let layout = try presentation(
        .failed(stage), info: HUDSessionInfo(refinementDestination: .claude)
      ).layout
      #expect(layout.shape == .card)
      #expect(layout.symbol == .warning)
      #expect(!layout.showsDestination)
    }
    let notice = try presentation(nil, notices: [.recordingSuppressed(.secureField)]).layout
    #expect(notice.shape == .card)
    #expect(notice.symbol == .info)
  }
}
