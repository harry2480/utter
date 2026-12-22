import Foundation
import UtterPersistence

/// 文体を調整（iTRN-12）で、訳すときに添える文体
public struct TranslationAppliedWritingStyle: Hashable, Sendable {
  /// 画面に出す名前
  public let name: String
  /// 送る指示
  public let instruction: String
  /// 訳す先が日本語のときだけ使うか
  public let japaneseOnly: Bool

  public init(name: String, instruction: String, japaneseOnly: Bool = false) {
    self.name = name
    self.instruction = instruction
    self.japaneseOnly = japaneseOnly
  }

  public init(_ style: TranslationWritingStyle) {
    self.init(name: style.name, instruction: style.instruction, japaneseOnly: style.japaneseOnly)
  }
}

// 指示は利用者が書いた文のため、文字列表現・リフレクションには名前と文字数だけを出す
extension TranslationAppliedWritingStyle: CustomStringConvertible, CustomReflectable {
  public var description: String {
    "TranslationAppliedWritingStyle(instructionLength: \(instruction.count), japaneseOnly: \(japaneseOnly))"
  }

  public var customMirror: Mirror {
    Mirror(
      self, children: ["instructionLength": instruction.count, "japaneseOnly": japaneseOnly],
      displayStyle: .struct)
  }
}
