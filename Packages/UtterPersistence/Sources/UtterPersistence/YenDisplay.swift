import Foundation

/// 推定費用（ドル）を円でも並べて出すための換算（#298）。
///
/// 表示のための換算だけで、予算の判定と記録はドルのまま（AI-04・AI-05 の表示の例外）。
/// レートは利用者が設定に入力したもので、自動では取りに行かない（ネットワークに出ない）
public struct YenDisplay: Hashable, Sendable {
  /// 1 ドルあたりの円
  public let yenPerDollar: Decimal

  /// 円での表示がオンで、レートを設定しているときだけ作れる
  public init?(settings: AppSettings) {
    guard settings.yenDisplayEnabled, let rate = settings.yenPerDollar else { return nil }
    yenPerDollar = rate
  }

  /// ドルの金額を円にした表示（例：「約 ¥63」）。ドル以外の通貨は換算しない（`nil`）
  public func text(for amount: Decimal, currencyCode: String) -> String? {
    guard currencyCode == "USD" else { return nil }
    var yen = amount * yenPerDollar
    var rounded = Decimal()
    NSDecimalRound(&rounded, &yen, 0, .plain)
    return "約 " + rounded.formatted(.currency(code: "JPY").locale(Locale(identifier: "ja_JP")))
  }

  /// 使ったレートの表示（例：「1 ドル = 150 円で計算」）
  public var rateText: String {
    "1 ドル = \(yenPerDollar.formatted(.number.locale(Locale(identifier: "ja_JP")))) 円で計算"
  }
}
