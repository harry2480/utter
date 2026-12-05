import Foundation
import Observation
import UtterPersistence

/// 本体アプリの「カスタムタブ」と「着せ替え」の画面（iOS-IME-06, iAC-17, #284）。
///
/// 作ったものは App Group のファイル（`KeyboardCustomizationStore`）に書き、キーボードは表示のたびに読む。
/// 変えるたびに保存し、保存できなければ画面の値を変えない。App Group を設定していないビルドでは保存先がなく、変えられない。
/// 編集のプレビューはキーの配置と色だけで、変換しない（本体アプリに変換エンジン・辞書を入れない）
@MainActor
@Observable
public final class KeyboardCustomizationModel {
  /// 画面に出している内容（保存できた値）
  public private(set) var customization = KeyboardCustomization()
  /// App Group を設定していて、キーボードと共有できるか
  public let isAvailable: Bool
  /// 直前の保存に失敗したか
  public private(set) var saveFailed = false
  /// 保存済みの内容を読めなかったか。画面は今の値を出し、変えるとその値で保存し直す
  public private(set) var loadFailed = false
  /// 保存済みの内容を読む権限がなかった（一時的に読めない）か。そのときは上書きして消さないよう、変えられない
  public private(set) var isLocked = false

  @ObservationIgnored private let store: KeyboardCustomizationStore?

  /// - Parameter store: App Group のファイル。App Group を設定していなければ `nil`
  public init(store: KeyboardCustomizationStore?) {
    self.store = store
    isAvailable = store != nil
    reload()
  }

  /// 保存済みの内容を読み直す（画面を開いたとき）
  public func reload() {
    guard let store else { return }
    do {
      customization = try store.load() ?? KeyboardCustomization()
      loadFailed = false
      isLocked = false
      saveFailed = false
    } catch {
      loadFailed = true
      // 壊れたファイルは上書きして直せるようにする。読む権限がない（ロック中など）ときは、残っている内容を消さないよう変えさせない
      isLocked = (error as? SharedResultStoreError) != .corruptedResult
    }
  }

  // MARK: カスタムタブ

  /// 空のタブを末尾に足す
  /// - Returns: 足したタブ。保存できなければ `nil`
  @discardableResult
  public func addTab(name: String) -> KeyboardCustomTab? {
    let tab = KeyboardCustomTab(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
    return update { $0.tabs.append(tab) } ? tab : nil
  }

  /// タブを書き換える（名前・大きさ・キー）。ないタブなら何もしない。名前は入力中の値のまま持つ（表示は `displayName`）
  @discardableResult
  public func updateTab(_ tab: KeyboardCustomTab) -> Bool {
    guard customization.tabs.contains(where: { $0.id == tab.id }) else { return false }
    let normalized = tab.normalized()
    return update { value in
      guard let index = value.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
      value.tabs[index] = normalized
    }
  }

  /// タブを消す
  public func removeTabs(at offsets: IndexSet) {
    update { $0.tabs = $0.tabs.removing(offsets) }
  }

  /// タブの並びを変える（タブバーの並び）
  public func moveTabs(from source: IndexSet, to destination: Int) {
    update { $0.tabs = $0.tabs.moving(source, to: destination) }
  }

  // MARK: 着せ替え

  /// 既定の色の着せ替えを足す
  /// - Returns: 足した着せ替え。保存できなければ `nil`
  @discardableResult
  public func addTheme(name: String) -> KeyboardTheme? {
    let theme = KeyboardTheme(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
    return update { $0.themes.append(theme) } ? theme : nil
  }

  /// 着せ替えを書き換える。ないものなら何もしない。前の背景画像を使わなくなれば、保存のときに消す。
  /// 名前は入力中の値のまま持つ（表示は `displayName`）
  @discardableResult
  public func updateTheme(_ theme: KeyboardTheme) -> Bool {
    guard customization.themes.contains(where: { $0.id == theme.id }) else { return false }
    return update { value in
      guard let index = value.themes.firstIndex(where: { $0.id == theme.id }) else { return }
      value.themes[index] = theme
    }
  }

  /// 着せ替えを消す。使っていたものなら既定の見た目に戻す
  public func removeThemes(at offsets: IndexSet) {
    update { value in
      let removed = offsets.filter { value.themes.indices.contains($0) }.map { value.themes[$0].id }
      value.themes = value.themes.removing(offsets)
      if let selected = value.selectedThemeID, removed.contains(selected) {
        value.selectedThemeID = nil
      }
    }
  }

  /// 使う着せ替えを選ぶ。`nil` なら既定の見た目
  public func selectTheme(_ id: UUID?) {
    guard id == nil || customization.themes.contains(where: { $0.id == id }) else { return }
    update { $0.selectedThemeID = id }
  }

  /// 背景画像（JPEG）を書く。着せ替えに名前を入れて `updateTheme` するまでは使われない
  /// （使わないまま残った画像は、次の保存のときに消す）
  /// - Returns: ファイル名。書けなければ `nil`
  public func saveBackgroundImage(_ jpegData: Data) -> String? {
    guard let store, !isLocked else { return nil }
    do {
      let name = try store.saveImage(jpegData)
      saveFailed = false
      return name
    } catch {
      saveFailed = true
      return nil
    }
  }

  /// 背景画像を読む（プレビュー）
  public func backgroundImageData(fileName: String) -> Data? {
    store?.imageData(fileName: fileName)
  }

  /// 内容を変えて保存する。保存できなければ画面の値を変えない
  @discardableResult
  private func update(_ change: (inout KeyboardCustomization) -> Void) -> Bool {
    guard let store, !isLocked else { return false }
    var next = customization
    change(&next)
    do {
      // 保存済みの内容を読めていないときは、そこで使っていた背景画像を消さない
      try store.save(next, removingUnusedImages: !loadFailed)
    } catch {
      saveFailed = true
      return false
    }
    customization = next
    saveFailed = false
    loadFailed = false
    return true
  }
}

extension Array {
  /// `offsets` の要素を除いたもの（範囲外は無視する）
  fileprivate func removing(_ offsets: IndexSet) -> [Element] {
    enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
  }

  /// `source` の要素を、元の並びで `destination`（移す前の位置）の前に移したもの（SwiftUI の `onMove` と同じ意味）
  fileprivate func moving(_ source: IndexSet, to destination: Int) -> [Element] {
    let moved = source.filter { indices.contains($0) }.map { self[$0] }
    let before = enumerated().filter { $0.offset < destination && !source.contains($0.offset) }
      .map(\.element)
    let after = enumerated().filter { $0.offset >= destination && !source.contains($0.offset) }
      .map(\.element)
    return before + moved + after
  }
}
