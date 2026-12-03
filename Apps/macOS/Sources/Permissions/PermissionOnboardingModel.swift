import Observation
import UtterCore

/// 権限オンボーディングの画面の状態を持つ（PERM-01, PERM-02）。判定は UtterCore の `PermissionOnboarding` が行う。
///
/// 権限の状態は画面を開いたとき・アプリが前面に来たとき・要求の後に取り直す（`refresh()`）。
/// 要求は `perform(_:)`（画面のボタン）からだけ行う。
@MainActor
@Observable
final class PermissionOnboardingModel {
  private(set) var onboarding: PermissionOnboarding
  /// 要求の途中。連打で要求を重ねないため、その間はボタンを無効にする
  private(set) var isPerforming = false
  /// 起動した utter.app がその場所からなくなったか（#391）。権限の状態が正しく取れないことがあるため、画面で案内する
  private(set) var isLaunchLocationMissing = false
  private let configuration: MacPermissionConfiguration
  private let access: any PermissionAccess
  private let defaults: PermissionDefaults
  private let launchLocation: AppLaunchLocation

  /// - Parameter launchLocation: 起動したアプリの場所。アプリの起動時に作ったもの（`AppLaunchLocation.current()`）を渡す
  init(
    configuration: MacPermissionConfiguration, access: any PermissionAccess,
    defaults: PermissionDefaults, launchLocation: AppLaunchLocation
  ) {
    self.configuration = configuration
    self.access = access
    self.defaults = defaults
    self.launchLocation = launchLocation
    onboarding = PermissionOnboarding(
      features: configuration.features, permissions: PermissionSnapshot(),
      requirements: configuration.requirements)
  }

  /// 権限の状態を取り直す。これまでに許可を観測した権限と比べて取り消しを示し、今回の観測を覚える（PERM-02）
  ///
  /// 起動したアプリがその場所からなくなっていれば、それも示す（#391）。そのときの「許可されていない」は、OS がこのアプリの
  /// 許可を確かめられないだけのことがあるため、「許可が取り消されました」とは示さない
  func refresh() {
    isLaunchLocationMissing = launchLocation.isMissing
    let snapshot = access.currentSnapshot()
    var history = defaults.history
    onboarding = PermissionOnboarding(
      features: configuration.features, permissions: snapshot,
      requirements: configuration.requirements,
      previous: isLaunchLocationMissing ? nil : history.previousSnapshot)
    history.record(snapshot)
    defaults.history = history
  }

  /// 段階の操作（要求・システム設定を開く）。利用者のボタン操作から呼ぶ
  func perform(_ step: PermissionOnboardingStep) async {
    guard !isPerforming, case .needed(let action, _) = step.state else { return }
    isPerforming = true
    defer { isPerforming = false }
    switch action {
    case .requestFromSystem:
      await access.request(step.permission)
    case .openSystemSettings:
      access.openSystemSettings(for: step.permission)
    case .notChangeableByUser:
      return
    }
    refresh()
  }
}
