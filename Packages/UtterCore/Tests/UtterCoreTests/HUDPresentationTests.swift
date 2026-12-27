import Testing

@testable import UtterCore

struct HUDPresentationTests {
  @Test(
    "REC-03: 読み上げを依頼するのは失敗と通知だけで、録音中・処理中の段階は読み上げない",
    arguments: [
      (HUDContent(status: .recording, notice: nil), nil),
      (HUDContent(status: .recognizing, notice: nil), nil),
      (HUDContent(status: .inserting, notice: nil), nil),
      (HUDContent(status: .failed(.insertion), notice: nil), "入れられませんでした"),
      (
        HUDContent(status: .recognizing, notice: .maxRecordingDurationReached),
        "文字にしています。最大録音時間に達したため、録音を停止しました"
      ),
      (
        HUDContent(status: nil, notice: .audioBufferLimitReached),
        "録音できる音声の上限に達したため、録音を停止しました"
      ),
    ] as [(HUDContent, String?)])
  func announcement(content: HUDContent, expected: String?) throws {
    #expect(try #require(HUDPresentation(content)).announcement == expected)
  }

  @Test("REC-05, AC-16: 通知が重なったら、状態の下に通知を順に並べて続けて読む")
  func multipleNoticesWithStatus() throws {
    let presentation = try #require(
      HUDPresentation(
        HUDContent(
          status: .refining,
          notices: [.maxRecordingDurationReached, .refinementFellBack(.networkUnavailable)])))

    #expect(presentation.indicator == .processing)
    #expect(presentation.title == "整えています")
    #expect(
      presentation.messages == [
        "最大録音時間に達したため、録音を停止しました", "ネットワークに接続できないため、この Mac で整えました",
      ])
    #expect(presentation.message == "最大録音時間に達したため、録音を停止しました")
    #expect(
      presentation.accessibilityLabel
        == "整えています。最大録音時間に達したため、録音を停止しました。ネットワークに接続できないため、この Mac で整えました")
    #expect(presentation.announcement == presentation.accessibilityLabel)
  }

  @Test("REC-05, AC-16: 通知だけを残しているときは、先頭の通知を1行目、残りを2行目以降に出す")
  func multipleLingeringNotices() throws {
    let presentation = try #require(
      HUDPresentation(
        HUDContent(
          status: nil, notices: [.audioBufferLimitReached, .refinementFellBack(.timeout)])))

    #expect(presentation.indicator == .notice)
    #expect(presentation.title == "録音できる音声の上限に達したため、録音を停止しました")
    #expect(presentation.messages == ["クラウド AI の応答が時間内に届かなかったため、この Mac で整えました"])
    #expect(
      presentation.announcement
        == "録音できる音声の上限に達したため、録音を停止しました。クラウド AI の応答が時間内に届かなかったため、この Mac で整えました")
  }

  @Test("REC-04, AC-16: 失敗の理由と退避の通知が重なったら、失敗の理由を先に出す")
  func failureReasonPrecedesFallback() throws {
    var hud = HUDState()
    var machine = SessionStateMachine()
    let t0 = ContinuousClock.now
    machine.start(at: t0)
    machine.stopRecording(at: t0)
    _ = try machine.handle(
      SessionEvent(token: try #require(machine.currentToken), kind: .recognitionCompleted))
    hud.update(from: machine, at: t0)
    hud.recordRefinementFallback(.timeout, for: try #require(machine.activeSession).id)
    _ = try machine.handle(
      SessionEvent(token: try #require(machine.currentToken), kind: .refinementCompleted))
    _ = try machine.handle(
      SessionEvent(token: try #require(machine.currentToken), kind: .failed))
    hud.update(from: machine, failureNotice: .microphoneAccessDenied, at: t0)

    #expect(
      hud.content(at: t0)?.notices == [.microphoneAccessDenied, .refinementFellBack(.timeout)])
  }

  @Test("REC-03, AC-16: 段階が変わっても同じ通知は読み直さず、新しい通知が加わったときと失敗は読み上げる")
  func announcementAfterPrevious() throws {
    func presentation(_ status: HUDStatus?, _ notices: [HUDNotice]) throws -> HUDPresentation {
      try #require(HUDPresentation(HUDContent(status: status, notices: notices)))
    }
    let limit = HUDNotice.audioBufferLimitReached
    let fallback = HUDNotice.refinementFellBack(.timeout)
    let recognizing = try presentation(.recognizing, [limit])
    let refining = try presentation(.refining, [limit])
    let refiningWithFallback = try presentation(.refining, [limit, fallback])
    let inserting = try presentation(.inserting, [limit, fallback])
    let lingering = try presentation(nil, [limit, fallback])

    // 隠していた後は読み上げる
    #expect(recognizing.announcement(after: nil) == recognizing.announcement)
    // 段階だけが変わったときは読み直さない
    #expect(refining.announcement(after: recognizing) == nil)
    #expect(inserting.announcement(after: refiningWithFallback) == nil)
    #expect(lingering.announcement(after: inserting) == nil)
    // 退避の通知が加わったら読み上げる
    #expect(refiningWithFallback.announcement(after: refining) == refiningWithFallback.announcement)
    // 通知のない段階は読み上げない
    #expect(try presentation(.refining, []).announcement(after: nil) == nil)
    // 失敗は直前の通知に含まれていても読み上げる
    let failure = try presentation(.failed(.insertion), [fallback])
    #expect(
      failure.announcement(after: inserting) == "入れられませんでした。クラウド AI の応答が時間内に届かなかったため、この Mac で整えました")
  }

  // MARK: - Realtime Preview（2.2節, AC-03）

  private static let transcript = HUDTranscript(confirmedText: "今日は", provisionalText: "いい天気")

  @Test(
    "AC-03: 認識テキストは録音中・認識中・整形中だけ持ち、他の段階と通知だけの表示では捨てる",
    arguments: [
      (HUDContent(status: .recording, notice: nil), true),
      (HUDContent(status: .recognizing, notice: .maxRecordingDurationReached), true),
      (HUDContent(status: .refining, notice: nil), true),
      (HUDContent(status: .inserting, notice: nil), false),
      (HUDContent(status: .failed(.recognition), notice: nil), false),
      (HUDContent(status: nil, notice: .audioBufferLimitReached), false),
    ] as [(HUDContent, Bool)])
  func transcriptOnlyWhileRecognizing(content: HUDContent, keeps: Bool) throws {
    let presentation = try #require(HUDPresentation(content, transcript: Self.transcript))
    #expect(presentation.transcript == (keeps ? Self.transcript : nil))
  }

  @Test("AC-03: 表示する文字がない認識テキストは持たない")
  func emptyTranscriptIsDropped() throws {
    let presentation = try #require(
      HUDPresentation(
        HUDContent(status: .recording, notice: nil),
        transcript: HUDTranscript(confirmedText: "", provisionalText: "")))
    #expect(presentation.transcript == nil)
  }

  @Test("AC-03, REC-03: 認識テキストは VoiceOver のラベル・読み上げに含めない")
  func transcriptIsNotSpoken() throws {
    let recording = try #require(
      HUDPresentation(HUDContent(status: .recording, notice: nil), transcript: Self.transcript))
    #expect(recording.accessibilityLabel == "録音中")
    #expect(recording.announcement == nil)

    let limited = try #require(
      HUDPresentation(
        HUDContent(status: .recognizing, notice: .audioBufferLimitReached),
        transcript: Self.transcript))
    #expect(limited.accessibilityLabel == "文字にしています。録音できる音声の上限に達したため、録音を停止しました")
  }

  @Test("AC-03, REC-06: 文字列表現・リフレクションに認識テキストを出さない")
  func descriptionHidesTranscript() throws {
    let presentation = try #require(
      HUDPresentation(HUDContent(status: .recording, notice: nil), transcript: Self.transcript))
    for text in [
      String(describing: presentation), String(reflecting: presentation),
      String(describing: Self.transcript), String(reflecting: Self.transcript),
      String(describing: Mirror(reflecting: presentation).children.map(\.value)),
    ] {
      #expect(!text.contains("今日は"))
      #expect(!text.contains("いい天気"))
    }
  }
}
