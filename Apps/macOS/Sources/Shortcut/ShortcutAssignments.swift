import UtterCore
import UtterPersistence

/// 録音と Edit Mode・翻訳・気軽に聞くのショートカットを、utter の中で同じ組み合わせを二重に登録しない順序で登録し直す
/// （REC-02, AC-14, #438）。
///
/// RegisterEventHotKey は、同じプロセスの中で登録済みの組み合わせを登録したときにも eventHotKeyExistsErr を返す
/// （CarbonEventsCore.h）。録音と Edit Mode の割当を入れ替えたとき（録音 A・Edit B → 録音 B・Edit A）に録音を先に
/// 登録し直すと、Edit Mode がまだ登録している B を二重に登録して失敗し、「他のアプリ」との競合として表示してしまう。
/// また、セッション中に録音の割当が変わると、録音は待機に戻るまで前の組み合わせを登録したままにする。そのため次の順で送る:
///
/// 1. Edit Mode が録音の新しい割当を登録していれば、録音より先に登録し直して手放させる
/// 2. 録音を登録し直す（セッション中なら待機に戻ってから。`GlobalShortcutController.update(_:)`）
/// 3. Edit Mode を、録音の割当と録音がいま登録している組み合わせの両方を避けて登録し直す
///
/// 翻訳・聞くは Edit Mode と同じく録音を避け、さらに先の機能（Edit Mode → 翻訳 → 聞くの順）の割当とも重ならないようにする。
/// 機能どうしで割当を入れ替えたときに相手がまだ登録している組み合わせを二重に登録しないよう、3 では割当の変わる機能を
/// すべて解除してから、順に登録し直す。翻訳・聞くは機能をオフにしている間は割り当てない（`update(from:)`）。
///
/// 録音が待機に戻ってから登録し直したときは `recordingRegistrationDidChange()` で 3 をやり直す。
@MainActor
final class ShortcutAssignments {
  private let editMode: FeatureShortcut
  private let translation: FeatureShortcut?
  private let ask: FeatureShortcut?
  private let updateRecording: @MainActor (GlobalShortcutSetting?) -> Void
  private let heldByRecording: @MainActor () -> KeyCombination?
  private var recording: GlobalShortcutSetting?
  private var editModeShortcut: KeyCombination?
  private var translationShortcut: KeyCombination?
  private var askShortcut: KeyCombination?

  /// - Parameters:
  ///   - editMode: Edit Mode のショートカットの登録
  ///   - translation: 翻訳のショートカットの登録。`nil` なら扱わない
  ///   - ask: 気軽に聞くのショートカットの登録。`nil` なら扱わない
  ///   - updateRecording: 録音の割当を送る（`ShortcutCoordinator.updateSetting(_:)`）
  ///   - heldByRecording: 録音がいま登録している組み合わせ（`ShortcutCoordinator.registeredCombination`）
  init(
    editMode: FeatureShortcut,
    translation: FeatureShortcut? = nil,
    ask: FeatureShortcut? = nil,
    updateRecording: @escaping @MainActor (GlobalShortcutSetting?) -> Void,
    heldByRecording: @escaping @MainActor () -> KeyCombination?
  ) {
    self.editMode = editMode
    self.translation = translation
    self.ask = ask
    self.updateRecording = updateRecording
    self.heldByRecording = heldByRecording
  }

  /// 保存された割当を送る。録音・各機能とも、前に送った割当と同じなら登録し直さない。
  /// - Parameters:
  ///   - translationShortcut: 翻訳のショートカット。機能がオフなら `nil` を渡す
  ///   - askShortcut: 気軽に聞くのショートカット。機能がオフなら `nil` を渡す
  func update(
    recording: GlobalShortcutSetting?, editModeShortcut: KeyCombination?,
    translationShortcut: KeyCombination? = nil, askShortcut: KeyCombination? = nil
  ) {
    let recordingChanged = recording != self.recording
    self.recording = recording
    self.editModeShortcut = editModeShortcut
    self.translationShortcut = translationShortcut
    self.askShortcut = askShortcut
    if recordingChanged {
      let held = features.compactMap { feature -> KeyCombination? in
        guard case .active(let combination) = feature.shortcut.status else { return nil }
        return combination
      }
      if let combination = recording?.combination, held.contains(combination) {
        applyFeatures()
      }
      updateRecording(recording)
    }
    applyFeatures()
    onFunctionChordsChange?(usesFunctionChords)
  }

  /// 保存された設定（UserDefaults の変更の通知で読み直したもの）の録音と各機能の割当を送る。
  /// 翻訳・聞くは機能をオフにしている間は割り当てない（#438）
  func update(from settings: AppSettings) {
    update(
      recording: GlobalShortcutSetting.fromSettings(settings),
      editModeShortcut: settings.editModeShortcut,
      translationShortcut: settings.translationEnabled ? settings.translationShortcut : nil,
      askShortcut: settings.askEnabled ? settings.askShortcut : nil)
  }

  /// 録音の登録が変わったとき（待機に戻ってから割当を登録したときなど）に呼ぶ
  func recordingRegistrationDidChange() {
    applyFeatures()
  }

  /// Fn＋キーの許可の変化を反映する（`FeatureShortcut.refreshChordPermission`, #469）
  func refreshChordPermissions() {
    for feature in features {
      feature.shortcut.refreshChordPermission()
    }
  }

  /// Fn＋キーを割り当てた機能があるか（オフの機能は数えない）。許可の定期的な確認は、これが `true` の間だけ動かす
  var usesFunctionChords: Bool {
    features.contains { $0.combination?.modifiers.contains(.function) == true }
  }

  /// `update` のたびに、Fn＋キーを割り当てた機能があるか（`usesFunctionChords`）を渡す
  var onFunctionChordsChange: (@MainActor (Bool) -> Void)?

  /// 登録する順の機能と、その割当
  private var features: [(shortcut: FeatureShortcut, combination: KeyCombination?)] {
    var result: [(FeatureShortcut, KeyCombination?)] = [(editMode, editModeShortcut)]
    if let translation { result.append((translation, translationShortcut)) }
    if let ask { result.append((ask, askShortcut)) }
    return result
  }

  /// 各機能を登録し直す。割当の変わる機能をすべて解除してから、先の機能の割当を避けて順に登録する
  private func applyFeatures() {
    let held = heldByRecording()
    let mode = recording?.mode ?? .toggle
    var plans:
      [(shortcut: FeatureShortcut, combination: KeyCombination?, others: [ShortcutBinding])] =
        []
    var earlier: [ShortcutBinding] = []
    for (shortcut, combination) in features {
      plans.append((shortcut, combination, earlier))
      if let combination {
        earlier.append(ShortcutBinding(id: shortcut.bindingID, combination: combination))
      }
    }
    for plan in plans {
      plan.shortcut.releaseIfChanging(
        to: plan.combination, recordingShortcut: recording?.combination, heldByRecording: held,
        recordingMode: mode, otherShortcuts: plan.others)
    }
    for plan in plans {
      plan.shortcut.apply(
        plan.combination, recordingShortcut: recording?.combination, heldByRecording: held,
        recordingMode: mode, otherShortcuts: plan.others)
    }
  }
}

extension ShortcutAssignments {
  /// 録音ショートカット（`ShortcutCoordinator`）と各機能のショートカットを結線し、起動時の割当を送る。
  ///
  /// 録音は `ShortcutCoordinator` の作成時に登録済みのため、ここでは Edit Mode を録音を避けて登録する
  /// （未割り当てなら何も登録しない）。セッション中に変わった録音の割当を待機に戻ってから登録したら、
  /// `ShortcutCoordinator.onStatusChange` で Edit Mode も登録し直す
  static func connect(
    recording shortcuts: ShortcutCoordinator, editMode: FeatureShortcut,
    translation: FeatureShortcut? = nil, ask: FeatureShortcut? = nil,
    initial settings: AppSettings
  ) -> ShortcutAssignments {
    let assignments = ShortcutAssignments(
      editMode: editMode, translation: translation, ask: ask,
      updateRecording: { [weak shortcuts] in shortcuts?.updateSetting($0) },
      heldByRecording: { [weak shortcuts] in shortcuts?.registeredCombination })
    shortcuts.onStatusChange = { [weak assignments] in
      assignments?.recordingRegistrationDidChange()
    }
    assignments.update(from: settings)
    return assignments
  }
}
