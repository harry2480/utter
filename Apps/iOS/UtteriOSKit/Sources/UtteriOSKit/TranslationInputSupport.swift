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

/// 画像を翻訳（iTRN-11）で、画像の中の文字を端末の中で読み取る。画像そのものは外へ送らない
public protocol TranslationImageTextReading: Sendable {
  /// 画像の中の文字を、読む順に1行ずつ返す。読めない画像なら投げる
  func readLines(in data: Data) async throws -> [String]
}

/// 画像を翻訳で、画像から文字を読み取れなかった理由
public enum TranslationImageReadProblem: Hashable, Sendable {
  case tooLarge
  case unreadable
  case noText

  public var message: String {
    switch self {
    case .tooLarge: "画像が大きすぎます（30 MB まで）。"
    case .unreadable: "画像を読み込めませんでした。"
    case .noText: "画像から文字を読み取れませんでした。"
    }
  }
}

/// 画像から文字を読み取っている状態
public enum TranslationImageReadState: Hashable, Sendable {
  case idle
  case reading
  case problem(TranslationImageReadProblem)

  /// 読み込む画像の大きさの上限（macOS と同じ）
  public static let maxBytes = 30 * 1024 * 1024
}
