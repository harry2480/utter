import Testing

@testable import UtterCore

/// HUD を出す場所（REC-03）
struct HUDPlacementTests {
  @Test(
    "REC-03: 挿入中・入力完了・失敗・通知は設定によらず上、録音中・認識中・整形中は設定の場所",
    arguments: HUDPlacement.allCases)
  func placementFollowsPresentation(setting: HUDPlacement) throws {
    func placement(_ content: HUDContent) throws -> HUDPlacement {
      setting.placement(for: try #require(HUDPresentation(content)))
    }
    #expect(try placement(HUDContent(status: .recording, notice: nil)) == setting)
    #expect(try placement(HUDContent(status: .recognizing, notice: nil)) == setting)
    #expect(try placement(HUDContent(status: .refining, notice: nil)) == setting)
    #expect(try placement(HUDContent(status: .inserting, notice: nil)) == .top)
    let completed = try #require(
      HUDPresentation(
        HUDContent(
          status: nil, notices: [], insertion: HUDInsertion(appName: "メモ", isConfirmed: true))))
    #expect(completed.indicator == .completed)
    #expect(setting.placement(for: completed) == .top)
    #expect(try placement(HUDContent(status: .failed(.insertion), notice: nil)) == .top)
    #expect(try placement(HUDContent(status: nil, notice: .maxRecordingDurationReached)) == .top)
  }
}
