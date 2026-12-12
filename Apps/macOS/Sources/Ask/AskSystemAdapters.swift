import AppKit
import UtterCore

/// 前面のアプリの表示名を読む（`AskAppNaming`）。画面に出すだけで送らない（CTX-03）
@MainActor
final class WorkspaceAskAppNaming: AskAppNaming {
  func displayName(forApp app: String) -> String? {
    NSRunningApplication.runningApplications(withBundleIdentifier: app).first?.localizedName
  }
}

/// クリップボードの文字列を読む（`AskClipboardReading`）。利用者が添えると選んだときだけ呼ばれる（ASK-03）
@MainActor
final class PasteboardAskClipboard: AskClipboardReading {
  private let pasteboard: NSPasteboard

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
  }

  func readText() -> String? {
    pasteboard.string(forType: .string)
  }
}

/// 回答を開いたときの入力欄へ入れる（`AskInserting`, ASK-05）。
///
/// 入力欄の記録（`target`）は `AskCoordinator` の `insertionTarget` と同じものを使い、記録した入力欄が前面に残っているかを
/// 挿入部品が確かめる。入れるたびに保存済みの除外アプリを読み直した判定で挿入部品を組み立てる（7章, AC-12）。
/// 入れられなければ挿入と同じプレビューへ退避し、成功不明でも再試行しない（INS-05）
@MainActor
final class SystemAskInserter: AskInserting {
  private let target: AccessibilityInsertionTarget
  private let preview: any InsertionPreviewPresenting
  private let sensitivePolicy: @MainActor () -> SensitiveInputPolicy

  init(
    target: AccessibilityInsertionTarget, preview: any InsertionPreviewPresenting,
    sensitivePolicy: @escaping @MainActor () -> SensitiveInputPolicy
  ) {
    self.target = target
    self.preview = preview
    self.sensitivePolicy = sensitivePolicy
  }

  func insert(_ text: String, recordedTarget: InsertionTargetID?) async -> InsertionReport {
    let executor = InsertionExecutor.system(
      preview: preview, target: target, sensitivePolicy: sensitivePolicy()
    ).executor
    return await executor.insert(text, recordedTarget: recordedTarget)
  }
}
