import Foundation
import Testing
import UtterAI
import UtterCore
import UtterPersistence

@testable import UtteriOSKit

/// 同意・API キー・予算の有無で、声で直す書き換えを Claude へ送るかを確かめる（iOS-04, AC-06, AC-12, AI-04）。
/// 送らないときは理由を返し、端末内で代わりに書き換えない。
@MainActor
struct CloudRevisionTests {
  private let temporaryDefaults: TemporaryDefaults
  private let settingsStore: AppSettingsStore
  private let keyStore = StubAPIKeyStore()
  private let original = "明日の会議は10時からです。"
  private let instruction = "会議を打ち合わせに変えて"
  private let revised = "明日の打ち合わせは10時からです。"
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  init() throws {
    temporaryDefaults = try TemporaryDefaults()
    settingsStore = AppSettingsStore(defaults: temporaryDefaults.defaults)
    try settingsStore.save(AppSettings(refinementEngine: .cloudAI))
  }

  private func month() throws -> YearMonth { try YearMonth(year: 2027, month: 1) }

  private func revision(
    provider: StubAIProvider, budgetSource: any CloudRefinementBudgetSource,
    sensitivity: @escaping @Sendable () -> SensitiveInputDecision = { .allowedInput }
  ) -> CloudRevision {
    let date = date
    return CloudRevision(
      settingsStore: settingsStore, apiKeyStore: keyStore, budgetSource: budgetSource,
      makeProvider: { _, _ in provider }, date: { date }, sensitivity: sensitivity)
  }

  private func setConsent(_ granted: Bool) throws {
    try ConsentSettingsController(store: settingsStore).setGranted(
      granted, for: CloudFixtures.claudeConsent)
  }

  private func saveKey() throws {
    try keyStore.save(APIKey("sk-ant-test"))
  }

  /// 予算の確認を待つ間に、別の画面で月次予算を設定した状態を作る。
  /// `lowerIfSet` なら、すでに予算があるときは上限を下げる（確かめ直している間の変更を再現する）
  private nonisolated static func setBudget(suiteName: String, lowerIfSet: Bool = false) async {
    await MainActor.run {
      guard let defaults = UserDefaults(suiteName: suiteName) else { return }
      let store = AppSettingsStore(defaults: defaults)
      var settings = store.load()
      let limit: Decimal = lowerIfSet && settings.monthlyBudget != nil ? 5 : 10
      settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: limit, currencyCode: "USD")
      try? store.save(settings)
    }
  }

  @Test("iOS-04: 同意・API キー・予算がそろえば、直す前の文章と指示を Claude へ1回だけ送り、推定費用を記録する")
  func allPresentRevises() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month()))

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .revised(revised))
    let requests = await provider.receivedEditRequests
    #expect(requests.map(\.selection) == [original])
    #expect(requests.map(\.instruction) == [instruction])
    #expect(await budget.finishCount == 1)
  }

  @Test("iOS-04, AC-12: API キーが未設定なら、予算を予約せず送信もしない")
  func missingKeyDoesNotSend() async throws {
    try setConsent(true)
    let provider = StubAIProvider(behavior: .respond(revised))
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month()))

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.apiKeyNotSet))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("iOS-04, AC-12: API キーを読み出せなければ（端末のロック中など）、予算を予約せず送信もしない")
  func unreadableKeyDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    keyStore.setFailure(.operationFailed(code: -25308), for: .load)
    let provider = StubAIProvider(behavior: .respond(revised))
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month()))

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.apiKeyUnavailable))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.beginCount == 0)
  }

  @Test("iOS-04, AI-04: 設定した予算の上限を確かめられなければ送信しない")
  func unavailableBudgetDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    let budget = StubBudgetSource(budget: nil)

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.budgetUnavailable(.notConfigured)))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.beginCount == 1)
  }

  @Test("AI-04: 予算なしで許可された後、確認を待つ間に月次予算が設定されたら、その予算で確かめ直してから送る")
  func budgetSetWhileWaitingIsChecked() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    let suiteName = temporaryDefaults.suiteName
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: month()), unlimited: true,
      onBegin: { await Self.setBudget(suiteName: suiteName) })

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .revised(revised))
    #expect(await provider.editCallCount == 1)
    #expect(await budget.beginCount == 2)
    #expect(await budget.finishCount == 1)
  }

  @Test("AI-04: 確認を待つ間に設定された月次予算で上限を確かめられなければ、送信しない")
  func budgetSetWhileWaitingUnavailableDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    let suiteName = temporaryDefaults.suiteName
    let budget = StubBudgetSource(
      budget: nil, unlimited: true, onBegin: { await Self.setBudget(suiteName: suiteName) })

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.budgetUnavailable(.notConfigured)))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.beginCount == 2)
  }

  @Test("AI-04: 確かめている間に月次予算が変わったら、古い上限で送らずに予約を取り消す")
  func budgetChangedWhileCheckingDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    var settings = settingsStore.load()
    settings.monthlyBudget = MonthlyBudgetSetting(limitAmount: 10, currencyCode: "USD")
    try settingsStore.save(settings)
    let provider = StubAIProvider(behavior: .respond(revised))
    let suiteName = temporaryDefaults.suiteName
    let budget = StubBudgetSource(
      budget: try CloudFixtures.generousBudget(month: month()),
      onBegin: { await Self.setBudget(suiteName: suiteName, lowerIfSet: true) })

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.budgetUnavailable(.settingsChangedWhileChecking)))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.beginCount == 1)
    #expect(await budget.finishCount == 1)
  }

  @Test("AC-06: 予算の確認を待つ間に同意を撤回したら送信せず、予算の記録は終える")
  func revokeWhileCheckingBudgetDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    // AppSettingsStore は Sendable でないため、同じ suite を別に開いて撤回する
    let suiteName = temporaryDefaults.suiteName
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month())) {
      await MainActor.run {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        _ = try? ConsentSettingsController(store: AppSettingsStore(defaults: defaults)).setGranted(
          false, for: CloudFixtures.claudeConsent)
      }
    }

    let outcome = try await revision(provider: provider, budgetSource: budget).revise(
      original, instruction: instruction)

    #expect(outcome == .failed(.consentNotGranted))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.finishCount == 1)
  }

  @Test("AC-06, #303: ルーターの中で、予約の前の確認の後に同意を撤回したら、予約の後の確認で気づき、送信せずに予約を取り消す")
  func revokeWhileReservingInRouterDoesNotSend() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised))
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month()))
    // ルーターは同意を確かめた後、予約の前に機密入力の判定を呼ぶ。そこで撤回を保存した後の写しの状態を作る
    // （保存が写しに届くことは `CloudRefinementTests.consentScreenUpdatesMirror` で確かめる）
    let mirror = settingsStore.consentMirror
    let revision = revision(
      provider: provider, budgetSource: budget,
      sensitivity: {
        mirror.update(ConsentState())
        return .allowedInput
      })

    let outcome = try await revision.revise(original, instruction: instruction)

    #expect(outcome == .failed(.consentNotGranted))
    #expect(await provider.editCallCount == 0)
    #expect(await budget.finishCount == 1)
  }

  @Test("iOS-04: 送った後にキャンセルされたら結果を返さず、課金されている可能性があるため推定費用は記録する")
  func cancelAfterSendingRecordsCost() async throws {
    try setConsent(true)
    try saveKey()
    let provider = StubAIProvider(behavior: .respond(revised), delay: .seconds(3600))
    let budget = StubBudgetSource(budget: try CloudFixtures.generousBudget(month: month()))
    let revision = revision(provider: provider, budgetSource: budget)
    let original = original
    let instruction = instruction

    let task = Task { @MainActor in
      try await revision.revise(original, instruction: instruction)
    }
    #expect(await waitUntilAsync { await provider.editCallCount == 1 })
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await budget.finishCount == 1)
  }

  @Test("iOS-04: 結果の文字列表現に本文を出さない")
  func outcomeDescriptionHidesText() {
    let outcome = CloudRevisionOutcome.revised(revised)

    #expect(!String(describing: outcome).contains("打ち合わせ"))
    #expect(!String(reflecting: outcome).contains("打ち合わせ"))
  }
}
