import ServiceManagement

/// ログイン項目としての utter の状態（WIN-06）
enum LoginItemStatus: Hashable, Sendable {
  case notRegistered
  case enabled
  /// 登録はあるが、システム設定で許可されていない（利用者がオフにした場合を含む）
  case requiresApproval
  /// システムがこのアプリのログイン項目を見つけられない。一度も登録していないアプリでも返る
  case notFound
}

/// ログイン項目の登録（WIN-06）。本番は `SystemLoginItemService`、テストは Stub に置き換える
@MainActor
protocol LoginItemService {
  var status: LoginItemStatus { get }
  func register() throws
  func unregister() throws
  /// システム設定の「ログイン項目」を開く
  func openSystemSettings()
}

/// `SMAppService.mainApp` で、このアプリ自身をログイン項目に登録する
struct SystemLoginItemService: LoginItemService {
  var status: LoginItemStatus {
    switch SMAppService.mainApp.status {
    case .notRegistered: .notRegistered
    case .enabled: .enabled
    case .requiresApproval: .requiresApproval
    case .notFound: .notFound
    @unknown default: .notFound
    }
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }

  func unregister() throws {
    try SMAppService.mainApp.unregister()
  }

  func openSystemSettings() {
    SMAppService.openSystemSettingsLoginItems()
  }
}
