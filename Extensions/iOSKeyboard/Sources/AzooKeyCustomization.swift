import AzooKeyUtils
import CustardKit
import Foundation
import KeyboardThemes
import KeyboardViews
import SwiftUI
import UIKit
import UtterPersistence

/// 本体アプリで作ったカスタムタブと着せ替えを、azooKey のカスタムタブ（CustardKit）とテーマに組み立てる（iOS-IME-06, iAC-17, #284）。
///
/// 表示のたびに、文字の面を出す前に App Group のファイルを読む。
/// - カスタムタブは azooKey の保存先（キーボード拡張自身の Library）に書き、タブバーに並べる。azooKey は表示・タブの移動のたびに読む。
///   utter が書いたタブは識別子の頭（`utter_`）で見分け、本体アプリで消したものは消す
/// - 着せ替えはファイルに書かず、表示のたびに azooKey のテーマを組み立てて渡す（背景画像は App Group から読む）
/// - フルアクセスがない・読めないときは、utter が書いたタブを外し、既定の見た目で動く（設定と同じ条件, iOS-IME-07）
@MainActor
enum AzooKeyCustomization {
  /// utter が azooKey に書いたカスタムタブの識別子の頭
  static let identifierPrefix = "utter_"

  /// 読んで azooKey に写す
  /// - Returns: 使う着せ替え（azooKey のテーマ）。既定の見た目なら `nil`
  static func apply(store: KeyboardCustomizationStore?, hasFullAccess: Bool) -> AzooKeyTheme? {
    let customization: KeyboardCustomization? =
      hasFullAccess ? (try? store?.load()) ?? nil : nil
    syncTabs(customization?.tabs ?? [])
    guard let store, let theme = customization?.selectedTheme else { return nil }
    let image = theme.backgroundImageFileName
      .flatMap(store.imageData(fileName:))
      .flatMap(UIImage.init(data:))
    return Self.theme(from: theme, image: image)
  }

  /// azooKey の保存先のカスタムタブとタブバーを、本体アプリで作ったものにそろえる
  static func syncTabs(_ tabs: [KeyboardCustomTab]) {
    var manager = CustardManager.load()
    let custards = tabs.map(custard(from:))
    let identifiers = Set(custards.map(\.identifier))
    var changed = false
    for identifier in manager.availableCustards
    where identifier.hasPrefix(identifierPrefix) && !identifiers.contains(identifier) {
      manager.removeCustard(identifier: identifier)
      changed = true
    }
    for custard in custards where (try? manager.custard(identifier: custard.identifier)) != custard
    {
      try? manager.saveCustard(custard: custard, metadata: .init(origin: .userMade))
      changed = true
    }
    // タブバー: 既定の項目の後に、作ったタブを本体アプリの並びで置く
    let tabBar = TabBarData(
      identifier: 0, lastUpdateDate: nil,
      items: TabBarData.default.items
        + custards.map { custard in
          TabBarItem(
            label: .text(custard.metadata.display_name), pinned: false,
            actions: [.moveTab(.custom(custard.identifier))])
        })
    if changed || !Self.isSame(tabBar, (try? manager.tabbar(identifier: 0))) {
      try? manager.saveTabBarData(tabBarData: tabBar)
    }
  }

  private static func isSame(_ lhs: TabBarData, _ rhs: TabBarData?) -> Bool {
    guard let rhs else { return false }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var left = lhs
    var right = rhs
    left.lastUpdateDate = nil
    right.lastUpdateDate = nil
    return (try? encoder.encode(left)) == (try? encoder.encode(right))
  }

  /// カスタムタブから azooKey のカスタムタブを作る。行・列は azooKey の格子（横の数が `rowCount`、縦の数が `columnCount`）に直す
  static func custard(from tab: KeyboardCustomTab) -> Custard {
    var keys: [CustardKeyPositionSpecifier: CustardInterfaceKey] = [:]
    for row in 0..<tab.rowCount {
      for column in 0..<tab.columnCount {
        guard let key = interfaceKey(from: tab.keys[row * tab.columnCount + column]) else {
          continue
        }
        keys[.gridFit(.init(x: Double(column), y: Double(row)))] = key
      }
    }
    return Custard(
      identifier: identifierPrefix + tab.id.uuidString.lowercased(),
      language: .none, input_style: .direct,
      metadata: CustardMetadata(custard_version: .v1_2, display_name: tab.displayName),
      interface: CustardInterface(
        keyStyle: .tenkeyStyle,
        keyLayout: .gridFit(.init(rowCount: tab.columnCount, columnCount: tab.rowCount)),
        keys: keys))
  }

  private static func interfaceKey(from key: KeyboardCustomKey) -> CustardInterfaceKey? {
    func custom(
      _ defaultLabel: CustardKeyLabelStyle, color: CustardKeyDesign.ColorType,
      _ actions: [CodableActionData], longpress: CodableLongpressActionData = .none
    ) -> CustardInterfaceKey {
      .custom(
        CustardInterfaceCustomKey(
          design: CustardKeyDesign(
            label: key.label.isEmpty ? defaultLabel : .text(key.label), color: color),
          press_actions: actions, longpress_actions: longpress, variations: []))
    }
    switch key.kind {
    case .empty:
      return nil
    case .input:
      let variations = KeyboardCustomKey.FlickDirection.allCases.compactMap {
        direction -> CustardInterfaceVariation? in
        guard let flick = key.flicks[direction], !flick.input.isEmpty else { return nil }
        return CustardInterfaceVariation(
          type: .flickVariation(Self.direction(direction)),
          key: CustardInterfaceVariationKey(
            design: CustardVariationKeyDesign(label: .text(flick.displayLabel)),
            press_actions: [.input(flick.input)], longpress_actions: .none))
      }
      return .custom(
        CustardInterfaceCustomKey(
          design: CustardKeyDesign(label: .text(key.displayLabel), color: .normal),
          press_actions: key.input.isEmpty ? [] : [.input(key.input)],
          longpress_actions: .none, variations: variations))
    case .delete:
      return custom(
        .systemImage("delete.left"), color: .special, [.delete(1)],
        longpress: .init(repeat: [.delete(1)]))
    case .space:
      return custom(.text("空白"), color: .special, [.input(" ")])
    case .enter:
      // 入力中は確定、そうでなければ改行し、入力欄に合わせて表示の変わる azooKey の改行キー（表示名は変えられない）
      return .system(.enter)
    case .cursorLeft:
      return custom(
        .systemImage("chevron.left"), color: .special, [.moveCursor(-1)],
        longpress: .init(repeat: [.moveCursor(-1)]))
    case .cursorRight:
      return custom(
        .systemImage("chevron.right"), color: .special, [.moveCursor(1)],
        longpress: .init(repeat: [.moveCursor(1)]))
    case .backToJapanese:
      return custom(.text("あいう"), color: .special, [.moveTab(.system(.user_japanese))])
    }
  }

  private static func direction(_ direction: KeyboardCustomKey.FlickDirection) -> FlickDirection {
    switch direction {
    case .left: .left
    case .top: .top
    case .right: .right
    case .bottom: .bottom
    }
  }

  /// 着せ替えから azooKey のテーマを作る
  static func theme(from theme: KeyboardTheme, image: UIImage?) -> AzooKeyTheme {
    let background = color(theme.backgroundColor)
    let text = color(theme.textColor)
    let key = color(theme.keyColor)
    return AzooKeyTheme(
      backgroundColor: .color(background),
      picture: image.map(ThemePicture.uiImage) ?? .none,
      textColor: .color(text),
      textFont: .regular,
      resultTextColor: .color(text),
      resultBackgroundColor: .color(image == nil ? background : background.opacity(0)),
      borderColor: .color(Color(white: 0, opacity: 0)),
      borderWidth: 0,
      normalKeyFillColor: .color(key),
      specialKeyFillColor: .color(color(theme.specialKeyColor)),
      // 押したキーは、キーの色を少し暗くする
      pushedKeyFillColor: .color(
        Color(
          .sRGB, red: theme.keyColor.red * 0.85, green: theme.keyColor.green * 0.85,
          blue: theme.keyColor.blue * 0.85, opacity: theme.keyColor.opacity)),
      suggestKeyFillColor: nil,
      suggestLabelTextColor: .color(text),
      keyShadow: nil)
  }

  private static func color(_ color: KeyboardTheme.Color) -> Color {
    Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.opacity)
  }
}
