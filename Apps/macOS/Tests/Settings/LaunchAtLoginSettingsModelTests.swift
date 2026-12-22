import Foundation
import Testing

/// 設定画面の「ログイン時に開く」（WIN-06）。ログイン項目の登録は Stub に置き換える。
@MainActor
struct LaunchAtLoginSettingsModelTests {
  private func model(_ service: StubLoginItemService) -> LaunchAtLoginSettingsModel {
    let model = LaunchAtLoginSettingsModel(service: service)
    model.refresh()
    return model
  }

  @Test("WIN-06: 画面を開いて状態を読むだけでは登録しない")
  func refreshDoesNotRegister() {
    let service = StubLoginItemService()
    let model = model(service)
    #expect(!model.isOn)
    #expect(service.calls.isEmpty)
  }

  @Test("WIN-06: オンにすると登録し、オフにすると解除する")
  func togglesRegistration() {
    let service = StubLoginItemService()
    let model = model(service)
    model.setEnabled(true)
    #expect(service.calls == [.register])
    #expect(model.isOn)
    model.setEnabled(false)
    #expect(service.calls == [.register, .unregister])
    #expect(!model.isOn)
    #expect(model.failure == nil)
  }

  @Test("WIN-06: 登録に失敗したらオフに戻り、文言を出す。次に成功したら消す")
  func registrationFailure() {
    let service = StubLoginItemService()
    service.fails = true
    let model = model(service)
    model.setEnabled(true)
    #expect(!model.isOn)
    #expect(model.failure?.message == "ログイン項目に登録できませんでした。")

    service.fails = false
    model.setEnabled(true)
    #expect(model.isOn)
    #expect(model.failure == nil)
  }

  @Test("WIN-06: 解除に失敗したらオンに戻り、文言を出す")
  func unregistrationFailure() {
    let service = StubLoginItemService(status: .enabled)
    service.fails = true
    let model = model(service)
    model.setEnabled(false)
    #expect(model.isOn)
    #expect(model.failure?.message == "ログイン項目から外せませんでした。")
  }

  @Test("WIN-06: 登録済みでエラーになっても、状態がオンなら失敗を出さない")
  func alreadyRegistered() {
    let service = StubLoginItemService(status: .enabled)
    service.fails = true
    let model = model(service)
    model.setEnabled(true)
    #expect(model.isOn)
    #expect(model.failure == nil)
  }

  @Test("WIN-06: 登録がないときの解除でエラーになっても、状態がオフなら失敗を出さない")
  func alreadyUnregistered() {
    let service = StubLoginItemService()
    service.fails = true
    let model = model(service)
    model.setEnabled(false)
    #expect(!model.isOn)
    #expect(model.failure == nil)
  }

  @Test("WIN-06: システム設定での許可が要るときは、失敗ではなく案内を出す")
  func requiresApproval() {
    let service = StubLoginItemService(status: .requiresApproval)
    service.fails = true
    let model = model(service)
    #expect(model.needsApproval)
    model.setEnabled(true)
    #expect(!model.isOn)
    #expect(model.needsApproval)
    #expect(model.failure == nil)
    model.openSystemSettings()
    #expect(service.calls == [.register, .openSystemSettings])
  }

  @Test("WIN-06: notFound は未登録でも返るため、オンにしても見つからないときだけ登録できない旨を出す")
  func notFound() {
    let service = StubLoginItemService(status: .notFound)
    let model = model(service)
    #expect(model.failure == nil)

    service.fails = true
    model.setEnabled(true)
    #expect(!model.isOn)
    #expect(model.failure == .appNotFound)

    service.fails = false
    model.setEnabled(true)
    #expect(model.isOn)
    #expect(model.failure == nil)
  }

  @Test("WIN-06: 読み直すと、システム設定側で変えた状態に合わせる")
  func refreshFollowsSystem() {
    let service = StubLoginItemService(status: .enabled)
    let model = model(service)
    #expect(model.isOn)
    service.status = .notRegistered
    model.refresh()
    #expect(!model.isOn)
  }

  @Test("WIN-06: 登録に失敗した後、システム設定側でオンにして戻ると、失敗の文言を消す")
  func refreshClearsFailure() {
    let service = StubLoginItemService()
    service.fails = true
    let model = model(service)
    model.setEnabled(true)
    #expect(model.failure != nil)
    service.status = .enabled
    model.refresh()
    #expect(model.isOn)
    #expect(model.failure == nil)
  }
}

@MainActor
private final class StubLoginItemService: LoginItemService {
  enum Call: Hashable {
    case register
    case unregister
    case openSystemSettings
  }

  var status: LoginItemStatus
  /// 登録・解除を失敗させる（状態は変えない）
  var fails = false
  private(set) var calls: [Call] = []

  init(status: LoginItemStatus = .notRegistered) {
    self.status = status
  }

  func register() throws {
    calls.append(.register)
    if fails { throw CocoaError(.featureUnsupported) }
    status = .enabled
  }

  func unregister() throws {
    calls.append(.unregister)
    if fails { throw CocoaError(.featureUnsupported) }
    status = .notRegistered
  }

  func openSystemSettings() {
    calls.append(.openSystemSettings)
  }
}
