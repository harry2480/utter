import Observation
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「ペット」画面の状態（PET-01, PET-02, #319）。
///
/// 保存する値（表示するか・種類・大きさ）と、保存しないプレビューの状態を持つ。
/// 「表示する場所」と「録音中と処理中だけ表示」は #332 で足す
struct PetScreenState: Equatable, Sendable {
  /// プレビューで切り替えられる状態（並び順が画面の並び順）
  static let previewMoods: [PetMood] = [.idle, .recording, .recognizing, .refining, .done, .failed]

  var isEnabled: Bool
  /// 保存済みのペットの識別子。知らない識別子（自作のペット #323 や、なくなった種類）もそのまま持ち、
  /// 表示の切り替えや大きさの変更では書き換えない。書き換えるのはペットを選んだとき（`kind` に代入したとき）だけ
  private(set) var petID: String
  var size: PetSize
  /// プレビューに出す状態。保存しない
  var previewMood: PetMood = .idle

  init(settings: AppSettings, previewMood: PetMood = .idle) {
    isEnabled = settings.petEnabled
    petID = settings.petID
    size = settings.petSize
    self.previewMood = previewMood
  }

  /// 選んでいるペット。知らない識別子なら、表示に使う既定のねこ
  var kind: PetKind {
    get { PetKind(id: petID) }
    set { petID = newValue.rawValue }
  }

  /// この画面で変えられる項目だけを `settings` に書いた値。ほかの項目（場所・録音中だけ表示・同意など）はそのまま
  func applying(to settings: AppSettings) -> AppSettings {
    var settings = settings
    settings.petEnabled = isEnabled
    settings.petID = petID
    settings.petSize = size
    return settings
  }
}

extension PetMood {
  /// ペット画面のプレビューの切り替えに出す名前
  var previewTitle: String {
    switch self {
    case .idle: "待機中"
    case .recording: "録音中"
    case .recognizing: "認識中"
    case .refining: "整形中"
    case .done: "入力完了"
    case .failed: "エラー"
    }
  }
}

extension PetSize {
  /// ペット画面の大きさの選択に出す名前
  var displayName: String {
    switch self {
    case .small: "小"
    case .medium: "中"
    case .large: "大"
    }
  }
}

/// 「ペット」画面のモデル（#319）。変えたらその場で保存し、画面の隅のペットに読み直させる。
///
/// 保存は `AppSettingsStore` の既存の流れ（読み込んだ最新の設定に、この画面の項目だけを書いて保存する）に従う。
/// HUD の横のペットは HUD を出すたびに設定を読むため、知らせる必要はない
@MainActor
@Observable
final class PetScreenModel {
  private(set) var state: PetScreenState
  /// 直前の保存に失敗したか。次に保存できたら消える
  private(set) var saveFailed = false

  private let store: AppSettingsStore
  private let onSaved: @MainActor () -> Void

  /// - Parameter onSaved: 保存できたとき（画面の隅のペットの `reloadSettings()`）
  init(store: AppSettingsStore, onSaved: @escaping @MainActor () -> Void = {}) {
    self.store = store
    self.onSaved = onSaved
    state = PetScreenState(settings: store.load())
  }

  /// 保存済みの値を読み直す（画面を開くたび。ほかの画面で変わった値も反映する）。プレビューの状態はそのまま、保存の失敗の表示は消す
  func reload() {
    state = PetScreenState(settings: store.load(), previewMood: state.previewMood)
    saveFailed = false
  }

  func setEnabled(_ isEnabled: Bool) {
    update { $0.isEnabled = isEnabled }
  }

  func select(_ kind: PetKind) {
    update { $0.kind = kind }
  }

  func setSize(_ size: PetSize) {
    update { $0.size = size }
  }

  /// プレビューの状態を切り替える。保存しない
  func preview(_ mood: PetMood) {
    state.previewMood = mood
  }

  private func update(_ change: (inout PetScreenState) -> Void) {
    var next = state
    change(&next)
    guard next != state else { return }
    do {
      try store.save(next.applying(to: store.load()))
    } catch {
      // 保存できなければ画面の値を進めない（保存済みの値と画面がずれないようにする）
      saveFailed = true
      return
    }
    state = next
    saveFailed = false
    onSaved()
  }
}
