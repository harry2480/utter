import AppKit
import Observation
import SwiftUI
import UtterCore

/// 設定画面の「ショートカット」の行（REC-01, REC-02, AC-14）。現在の割当と、「記録」「解除」のボタンを出す。
/// 共通の設定の行（`UtterSettingRow`）に載せ、説明は行の補足、保存時の問題は行の下に出す（#334）。
///
/// 録音ショートカットと Edit Mode のショートカットで共有する。どの項目を編集するかは `shortcut` で選ぶ。
/// 記録した組み合わせは `SettingsForm` の `shortcut` の項目に入れるだけで、ほかの項目と同じくすぐに保存する。
/// 記録中だけ設定ウインドウのキー入力を受け取り、画面が消えたとき（ウインドウを閉じた・タブを移った）、
/// 設定ウインドウがキーウインドウでなくなったとき（辞書などほかのウインドウに移った）、
/// アプリが前面でなくなったときに記録をやめる。
struct RecordingShortcutRow: View {
  @Bindable var model: SettingsModel
  /// 行の見出し
  var title = "ショートカット"
  /// 編集する項目
  var shortcut: WritableKeyPath<SettingsForm, KeyCombination?> = \.recordingShortcut
  /// この行の下に出す保存時の問題
  var issueKinds: Set<SettingsIssue> = [.recordingShortcut]
  /// 修飾キー1つの単独（右 Option 等）を受け付けるか（#390）。録音ショートカットだけ。Edit Mode のショートカットは受け付けない
  var acceptsModifierOnly = true
  /// 行の補足に出す説明
  var caption =
    "Command・Option・Control のいずれかを含む組み合わせ、F1〜F20、または Fn や右 Option などの修飾キー1つ（押して離す）を割り当てられます。"
    + "Fn は、録音のしかたが「押して開始、もう一度押して停止」のときだけ使えます。修飾キー1つのときは、入力監視の許可が要ります。"
  @State private var recording = ShortcutRecordingMonitor()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      UtterSettingRow(title: title, detail: caption) {
        HStack {
          Text(shortcutText)
            .foregroundStyle(
              recording.isRecording ? UtterTheme.windowSecondaryText : UtterTheme.windowText)
          if recording.isRecording {
            Button("取り消す") { recording.stop() }
          } else {
            Button("記録") {
              // ボタンを押した直後のキーウインドウが設定ウインドウ
              recording.start(
                systemShortcuts: SystemShortcuts.loadEnabledBindings(), in: NSApp.keyWindow,
                modifierOnlyMode: acceptsModifierOnly ? model.form.recordingTrigger : nil,
                // 機能のショートカット（修飾キー単独を受け付けない行）は Fn＋キーを受け付ける（#469）
                acceptsFunctionChord: !acceptsModifierOnly
              ) {
                model.form[keyPath: shortcut] = $0
              }
            }
            Button("解除") { model.form[keyPath: shortcut] = nil }
              .disabled(model.form[keyPath: shortcut] == nil)
          }
        }
        .fixedSize()
      }
      if recording.isRecording {
        SettingsCaption(promptText)
      }
      if let issue = recording.issue {
        SettingsErrorText(issue.message)
      }
      IssueText(issues: model.issues(in: issueKinds))
      // Fn 単独のときの🌐キーの注意（録音ショートカットだけ。Edit Mode のショートカットは Fn 単独を受け付けない）
      if acceptsModifierOnly {
        GlobeKeyUsageNotice(recordingShortcut: model.form[keyPath: shortcut]) {
          SettingsErrorText($0)
        }
      }
    }
    // ウインドウを閉じた・タブを移ったときに、記録中のモニターを外す
    .onDisappear { recording.stop() }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
    ) { _ in recording.stop() }
  }

  /// 割当の欄。記録中は短い表示だけにし、案内は行の下に出す（`ShortcutRecorder.waitingText`）
  private var shortcutText: String {
    recording.isRecording
      ? ShortcutRecorder.waitingText
      : ShortcutRecorder.displayText(for: model.form[keyPath: shortcut])
  }

  /// 記録中に行の下に出す案内
  private var promptText: String {
    acceptsModifierOnly ? ShortcutRecorder.modifierOnlyPromptText : ShortcutRecorder.promptText
  }
}

/// 録音ショートカットの記録中だけ、`NSEvent` のローカルモニターでキー入力を受け取る（REC-01）。
///
/// 解釈は `ShortcutRecorder`（純粋な値型）が行い、ここはモニターの付け外しと結果の受け渡しだけを持つ。
/// 記録中の設定ウインドウでの通常のキーの押下は utter のほかの操作（⌘W・Return での保存など）に渡さない。
/// ほかのウインドウ（辞書の編集など）へのキー入力は奪わず、記録をやめてそのまま渡す。
/// ローカルモニターは utter が前面のときのキー入力だけを受け取り、ほかのアプリの入力は受け取らない。
/// 入力されたキーはログに出さない。
@MainActor
@Observable
final class ShortcutRecordingMonitor {
  private(set) var isRecording = false
  /// 直前のキー入力を割り当てられなかった理由。記録の開始・終了で消える
  private(set) var issue: ShortcutRecordingIssue?
  @ObservationIgnored private var recorder: ShortcutRecorder?
  @ObservationIgnored private var monitor: Any?
  @ObservationIgnored private var onRecord: ((KeyCombination) -> Void)?
  /// 記録を始めたウインドウの番号。`nil` ならウインドウで絞らない
  @ObservationIgnored private var windowNumber: Int?
  /// 記録を始めたウインドウがキーウインドウでなくなった通知の登録
  @ObservationIgnored private var resignKeyObserver: (any NSObjectProtocol)?
  /// 記録中として数えているか（`ShortcutRecordingActivity`）
  @ObservationIgnored private var countsAsActive = false

  /// 記録を始める。割り当てられる組み合わせを受け取ったら `onRecord` を呼んで記録を終える。
  /// - Parameters:
  ///   - window: 記録を受け付けるウインドウ（設定ウインドウ）。ほかのウインドウへの入力は奪わない
  ///   - modifierOnlyMode: 修飾キー単独を受け付けるときの録音の操作方式（`ShortcutRecorder`）。受け付けないなら `nil`
  ///   - acceptsFunctionChord: Fn＋キーを受け付けるか（機能のショートカットだけ, #469）
  func start(
    systemShortcuts: [ShortcutBinding], in window: NSWindow?,
    modifierOnlyMode: ShortcutTriggerMode?, acceptsFunctionChord: Bool = false,
    onRecord: @escaping (KeyCombination) -> Void
  ) {
    stop()
    // ほかの行が記録中なら、ここでやめさせる
    ShortcutRecordingActivity.begin { [weak self] in self?.stop() }
    countsAsActive = true
    // 記録を始めたときに押されている修飾キーは、すべて離すまで単独の記録に使わない
    recorder = ShortcutRecorder(
      systemShortcuts: systemShortcuts, modifierOnlyMode: modifierOnlyMode,
      heldModifiers: ShortcutRecorder.modifiers(from: NSEvent.modifierFlags),
      acceptsFunctionChord: acceptsFunctionChord)
    self.onRecord = onRecord
    windowNumber = window?.windowNumber
    isRecording = true
    if let window {
      resignKeyObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.stop() }
      }
    }
    let mask: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]
    monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      let eventWindowNumber = event.windowNumber
      let isOtherWindow = MainActor.assumeIsolated {
        self?.isOtherWindow(eventWindowNumber) ?? false
      }
      if isOtherWindow {
        // ほかのウインドウへの入力は奪わない。記録はやめる
        MainActor.assumeIsolated { self?.stop() }
        return event
      }
      let isKeyDown = event.type == .keyDown
      let modifiers = ShortcutRecorder.modifiers(from: event.modifierFlags)
      // キーリピートは最初の押下の続きのため渡さない（押下と同じく、ほかの操作にも渡さない）
      let recorderEvent: ShortcutRecorder.Event?
      if !isKeyDown {
        recorderEvent = .flagsChanged(keyCode: event.keyCode, modifiers: modifiers)
      } else if event.isARepeat {
        recorderEvent = nil
      } else {
        recorderEvent = .keyDown(keyCode: event.keyCode, modifiers: modifiers)
      }
      if let recorderEvent {
        // ローカルモニターはメインスレッドで呼ばれる
        MainActor.assumeIsolated { self?.handle(recorderEvent) }
      }
      // 修飾キーの変化はそのまま渡す（押したままの表示などを崩さない）
      return isKeyDown ? nil : event
    }
  }

  /// 記録をやめ、モニターを外す。記録していなければ何もしない
  func stop() {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    monitor = nil
    if let resignKeyObserver {
      NotificationCenter.default.removeObserver(resignKeyObserver)
    }
    resignKeyObserver = nil
    windowNumber = nil
    recorder = nil
    onRecord = nil
    isRecording = false
    issue = nil
    if countsAsActive {
      ShortcutRecordingActivity.end()
      countsAsActive = false
    }
  }

  isolated deinit {
    if let monitor {
      NSEvent.removeMonitor(monitor)
    }
    if let resignKeyObserver {
      NotificationCenter.default.removeObserver(resignKeyObserver)
    }
    if countsAsActive {
      ShortcutRecordingActivity.end()
    }
  }

  /// 記録を始めたウインドウとは別のウインドウへの入力か
  private func isOtherWindow(_ number: Int) -> Bool {
    guard let windowNumber else { return false }
    return number != windowNumber
  }

  private func handle(_ event: ShortcutRecorder.Event) {
    guard var recorder else { return }
    let outcome = recorder.handle(event)
    self.recorder = recorder
    guard let outcome else { return }
    switch outcome {
    case .recorded(let combination):
      let onRecord = self.onRecord
      stop()
      onRecord?(combination)
    case .cancelled:
      stop()
    case .rejected(let reason):
      issue = reason
    }
  }
}
