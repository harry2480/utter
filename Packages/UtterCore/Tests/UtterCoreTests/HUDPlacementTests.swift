import Testing

@testable import UtterCore

/// HUD を出す場所（REC-03）
struct HUDPlacementTests {
  @Test(
    "REC-03: 入力完了・失敗・通知は設定によらず上、録音中・処理中は設定の場所",
    arguments: HUDPlacement.allCases)
  func placementFollowsIndicator(setting: HUDPlacement) {
    #expect(setting.placement(for: .completed) == .top)
    #expect(setting.placement(for: .failure) == .top)
    #expect(setting.placement(for: .notice) == .top)
    #expect(setting.placement(for: .recording) == setting)
    #expect(setting.placement(for: .processing) == setting)
  }
}
