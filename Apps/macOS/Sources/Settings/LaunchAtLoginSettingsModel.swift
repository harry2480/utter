import Foundation
import Observation

/// 設定画面の「ログイン時に開く」の状態と操作（WIN-06）。
///
/// オンかオフかは保存せず、システムの状態（`LoginItemService.status`）を正とする。システム設定で切り替えても
/// 食い違わないようにするため。登録は利用者がトグルを押したときだけ行い、起動時などに自動では行わない。
@MainActor
@Observable
final class LaunchAtLoginSettingsModel {
  /// 直前の操作の失敗
  enum Failure: Hashable, Sendable {
    case registrationFailed
    case unregistrationFailed
    /// 登録しようとしたが、システムがこのアプリを見つけられない（ビルドフォルダの中のアプリなど）
    case appNotFound

    var message: String {
      switch self {
      case .registrationFailed: "ログイン項目に登録できませんでした。"
      case .unregistrationFailed: "ログイン項目から外せませんでした。"
      case .appNotFound:
        "このアプリはログイン項目に登録できません。utter を「アプリケーション」フォルダに置き、そこから起動してください。"
      }
    }
  }

  private(set) var status = LoginItemStatus.notRegistered
  private(set) var failure: Failure?

  private let service: any LoginItemService

  init(service: any LoginItemService) {
    self.service = service
  }

  var isOn: Bool { status == .enabled }

  /// システム設定での許可が要ることを案内するか
  var needsApproval: Bool { status == .requiresApproval }

  /// システムの状態を読み直す（画面を開いたとき・アプリが前面に戻ったとき）
  func refresh() {
    status = service.status
    failure = nil
  }

  /// すぐに登録・解除する。成否は、操作の後のシステムの状態で決める
  /// （すでに登録済みのときや、許可が要るときもエラーが投げられるため）
  func setEnabled(_ enabled: Bool) {
    do {
      if enabled {
        try service.register()
      } else {
        try service.unregister()
      }
    } catch {
      let code = (error as NSError).code
      AppLog.settings.error(
        "ログイン項目の変更に失敗 enabled=\(enabled, privacy: .public) code=\(code, privacy: .public)")
    }
    refresh()
    switch (enabled, status) {
    case (true, .notRegistered): failure = .registrationFailed
    case (true, .notFound): failure = .appNotFound
    case (false, .enabled): failure = .unregistrationFailed
    default: break
    }
  }

  func openSystemSettings() {
    service.openSystemSettings()
  }
}
