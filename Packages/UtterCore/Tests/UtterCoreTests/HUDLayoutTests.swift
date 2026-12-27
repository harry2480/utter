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

  /// 表示内容と、その形・記号の組
  struct LayoutCase: Sendable {
    var status: HUDStatus?
    var notices: [HUDNotice] = []
    var insertion: HUDInsertion?
    var info = HUDSessionInfo()
    var shape: HUDLayout.Shape
    var symbol: HUDLayout.Symbol
  }

  private static let slack = HUDInsertion(appName: "Slack", isConfirmed: true)
  private static let cloudRefinement = HUDSessionInfo(refinementDestination: .claude)

  static let layoutCases: [LayoutCase] = [
    // 録音中はマイクのカプセル。録音中の通知（上限の通知など）もカプセルの下の枠に出し、カードにしない
    LayoutCase(status: .recording, shape: .capsule, symbol: .microphone),
    LayoutCase(
      status: .recording, notices: [.maxRecordingDurationReached], shape: .capsule,
      symbol: .microphone),
    // 認識中・整形中・挿入中は、通知がなければスピナーのカプセル
    LayoutCase(status: .recognizing, shape: .capsule, symbol: .spinner),
    LayoutCase(status: .refining, shape: .capsule, symbol: .spinner),
    LayoutCase(status: .inserting, shape: .capsule, symbol: .spinner),
    // 処理中に整形の退避などの通知が重なったら、理由を出すカードにする
    LayoutCase(
      status: .recognizing, notices: [.maxRecordingDurationReached], shape: .card,
      symbol: .spinner),
    // 入力完了は、通知がなければチェックのカプセル、通知が重なればカード
    LayoutCase(insertion: slack, shape: .capsule, symbol: .checkmark),
    LayoutCase(
      notices: [.maxRecordingDurationReached], insertion: slack, shape: .card,
      symbol: .checkmark),
    // 失敗はカード（整形の送信先が決まっていても送信先は出さない）
    LayoutCase(
      status: .failed(.recognition), notices: [.speechRecognitionNotConfigured], shape: .card,
      symbol: .warning),
    LayoutCase(
      status: .failed(.recording), info: cloudRefinement, shape: .card, symbol: .warning),
    LayoutCase(
      status: .failed(.refinement), info: cloudRefinement, shape: .card, symbol: .warning),
    LayoutCase(
      status: .failed(.insertion), info: cloudRefinement, shape: .card, symbol: .warning),
    // 通知だけを残している間はカード
    LayoutCase(notices: [.recordingSuppressed(.secureField)], shape: .card, symbol: .info),
  ]

  @Test(
    "録音中はマイク、処理中はスピナー、入力完了はチェックのカプセル。失敗・通知だけの表示と、処理中・入力完了に通知が重なったときはカード",
    arguments: layoutCases)
  func shapeAndSymbol(_ layoutCase: LayoutCase) throws {
    let layout = try presentation(
      layoutCase.status, notices: layoutCase.notices, insertion: layoutCase.insertion,
      info: layoutCase.info
    ).layout
    #expect(layout.shape == layoutCase.shape)
    #expect(layout.symbol == layoutCase.symbol)
    // どの組もクラウドへ送っている間ではないため、送信先は出さない
    #expect(!layout.showsDestination)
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
}
