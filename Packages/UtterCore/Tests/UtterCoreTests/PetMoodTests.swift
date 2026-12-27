import Testing

@testable import UtterCore

@Suite("ペットの表情を決める状態（PET-01, #317）")
struct PetMoodTests {
  private func mood(
    _ status: HUDStatus?, notices: [HUDNotice] = [], insertion: HUDInsertion? = nil
  ) -> PetMood {
    PetMood(HUDPresentation(HUDContent(status: status, notices: notices, insertion: insertion)))
  }

  @Test("HUD を出していないときは待機")
  func idleWithoutPresentation() {
    #expect(PetMood(nil) == .idle)
    #expect(PetMood(indicator: nil, stage: nil) == .idle)
    // 段階だけが残っていても、HUD を出していなければ待機
    #expect(PetMood(indicator: nil, stage: .refinement) == .idle)
  }

  @Test("HUD の状態ごとの表情")
  func statusMapping() {
    #expect(mood(.recording) == .recording)
    #expect(mood(.recognizing) == .recognizing)
    #expect(mood(.refining) == .refining)
    // 挿入は整形の続きとして整形中にまとめる
    #expect(mood(.inserting) == .refining)
    #expect(mood(.failed(.recognition)) == .failed)
    #expect(mood(nil, insertion: HUDInsertion(appName: "メモ", isConfirmed: true)) == .done)
    // 確かめられない挿入も入力完了
    #expect(mood(nil, insertion: HUDInsertion(appName: "メモ", isConfirmed: false)) == .done)
  }

  @Test("通知だけを残しているとき（機密入力で録音しなかったなど）は待機")
  func noticeOnlyIsIdle() {
    #expect(mood(nil, notices: [.recordingSuppressed(.secureField)]) == .idle)
  }

  @Test("通知が重なっても、状態の表情を優先する")
  func noticesDoNotOverrideStatus() {
    #expect(mood(.recording, notices: [.maxRecordingDurationReached]) == .recording)
    #expect(mood(.recognizing, notices: [.maxRecordingDurationReached]) == .recognizing)
    #expect(
      mood(
        nil, notices: [.maxRecordingDurationReached],
        insertion: HUDInsertion(appName: "メモ", isConfirmed: true)) == .done)
  }
}
