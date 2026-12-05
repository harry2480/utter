import Foundation
import Speech

/// 端末に入っているモデルのロケールを、認識の間だけこのプロセスで予約する（STT Worker 用, 4章, PERM-03）。
///
/// `AssetInventory.status` はロケールを予約したプロセスでだけ `.installed` を返し、bundle ID を持つプロセスは予約していない
/// ロケールで解析を始められない（実機の macOS 27.2.1 で "unallocated locales"）。本体アプリが予約して取得したモデルを、
/// 別の bundle ID の STT Worker から使うため、認識の間だけ Worker でも予約する。予約はダウンロードしない。
///
/// 認識が終わったら解除するため、Worker の予約は認識の外には残らない。本体アプリが「モデルを削除」で自分の予約を
/// 解除すれば、macOS がモデルを消せる（本体アプリは自分の予約がなければ録音を始めない, `ModelAvailabilityGatedRecognizer`）。
/// 予約はプロセスの終了後も残るため、認識中に Worker が異常終了すると残る。そこでプロセスで最初に予約する前に、
/// このプロセス（bundle ID）の予約をすべて解除する（Worker は認識の外で予約を持たないため）。異常終了の後、
/// 次の録音の前に本体アプリでモデルを削除した場合は、Worker が呼ばれないため残る（既知の制限, docs/アーキテクチャ.md）。
/// 同じロケールの認識が重なっても（キャンセル直後の次の録音など）、最後の認識が終わるまで解除しない。
/// OS への予約・解除は呼んだ順に1つずつ行い、`acquire` は予約が済むまで戻らない（後から来た認識も、先の予約の完了を待つ）
actor InstalledLocaleReservations {
  /// OS への予約・解除。テストでは差し替える
  struct Operations: Sendable {
    var reserve: @Sendable (Locale) async -> Void
    var release: @Sendable (Locale) async -> Void
    /// このプロセスの予約をすべて解除する（前のプロセスが異常終了して残った予約の後始末）
    var releaseAll: @Sendable () async -> Void
  }

  /// プロセス全体で1つ
  static let shared = InstalledLocaleReservations(operations: .assetInventory)

  private let operations: Operations
  /// ロケール（BCP 47）ごとの、予約を持っている認識の数
  private var holders: [String: Int] = [:]
  /// 最後に積んだ OS への操作。次の操作はこれの後に行う
  private var lastOperation: Task<Void, Never>?
  /// 残った予約の後始末を積んだか
  private var cleanedUp = false

  init(operations: Operations) {
    self.operations = operations
  }

  /// 認識を始める前に呼ぶ。このロケールを持つ最初の認識なら予約する
  func acquire(_ locale: Locale) async {
    let key = locale.identifier(.bcp47)
    holders[key, default: 0] += 1
    guard holders[key] == 1 else {
      // 先の認識の予約がまだ終わっていなければ、それを待つ
      await lastOperation?.value
      return
    }
    if !cleanedUp {
      cleanedUp = true
      enqueueWithoutWaiting { [operations] in await operations.releaseAll() }
    }
    await enqueue { [operations] in await operations.reserve(locale) }
  }

  /// 認識が終わったら呼ぶ。このロケールを持つ最後の認識なら予約を解除する。持っていなければ何もしない
  func release(_ locale: Locale) async {
    let key = locale.identifier(.bcp47)
    guard let count = holders[key] else { return }
    guard count == 1 else {
      holders[key] = count - 1
      return
    }
    holders[key] = nil
    await enqueue { [operations] in await operations.release(locale) }
  }

  /// 予約を持っている認識の数（テスト用）
  func holderCount(of locale: Locale) -> Int {
    holders[locale.identifier(.bcp47), default: 0]
  }

  private func enqueue(_ operation: @escaping @Sendable () async -> Void) async {
    await enqueueWithoutWaiting(operation).value
  }

  @discardableResult
  private func enqueueWithoutWaiting(
    _ operation: @escaping @Sendable () async -> Void
  ) -> Task<Void, Never> {
    let previous = lastOperation
    let task = Task {
      await previous?.value
      await operation()
    }
    lastOperation = task
    return task
  }
}

extension InstalledLocaleReservations.Operations {
  /// `AssetInventory` による予約・解除。失敗は無視する（予約できなければ `.installed` にならず、認識が `modelUnavailable` で終わる）
  static let assetInventory = Self(
    reserve: { locale in _ = try? await AssetInventory.reserve(locale: locale) },
    release: { locale in
      // `reservedLocales` は予約したロケールの variant を返しうるため、対応する予約を探して解除する
      let reserved = await AssetInventory.reservedLocales
      guard let match = SpeechAnalyzerAssets.reservation(matching: locale, in: reserved) else {
        return
      }
      _ = await AssetInventory.release(reservedLocale: match)
    },
    releaseAll: {
      for locale in await AssetInventory.reservedLocales {
        _ = await AssetInventory.release(reservedLocale: locale)
      }
    })
}
