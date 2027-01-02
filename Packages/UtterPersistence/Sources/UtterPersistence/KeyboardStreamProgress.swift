import Foundation
import UtterCore

/// 話しながら入れる録音（iOS-13）で、キーボードが入力欄へ入れ終えた量。
///
/// 止めた後の結果から入れ終えた分を除くために使う（同じ文字を二重に入れない, iAC-04）。本文は持たない。
/// 量は `Unicode.Scalar` の数で数える。文字（`Character`）の数は、後ろに足した文字と結合して変わることがあるため
public struct KeyboardStreamProgress: Hashable, Sendable, Codable {
  public let sessionID: SessionID
  public let insertedScalars: Int

  public init(sessionID: SessionID, insertedScalars: Int) {
    self.sessionID = sessionID
    self.insertedScalars = insertedScalars
  }

  /// `text` のうち、先頭の `insertedScalars` を除いた残り
  static func remainder(of text: String, after insertedScalars: Int) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.dropFirst(max(insertedScalars, 0))))
  }
}

/// 話しながら入れ終えた量の置き場所（iOS-13）。本番は `StandbySessionStore`
public protocol KeyboardStreamProgressStoring: Sendable {
  func saveStreamProgress(_ progress: KeyboardStreamProgress) async throws
  func loadStreamProgress(for sessionID: SessionID) async throws -> KeyboardStreamProgress?
}

extension StandbySessionStore: KeyboardStreamProgressStoring {}

/// 話しながら入れ終えた分を、保存済みの結果から除いた結果（iOS-13）
public enum KeyboardStreamSettlement: Hashable, Sendable {
  /// 除いた。残りが挿入を待っている（入れ終えた分がなければ全体）
  case remaining
  /// 残りがなく、結果を挿入済みとして消した
  case nothingLeft
  /// 除けなかった（結果がない・挿入を待っていない・読み書きに失敗した）。自動では入れない
  case unavailable
}

/// 話しながら入力欄へ入れる口（iOS-13）。`UITextDocumentProxy` を使う実装はキーボード拡張側に置く
@MainActor
public protocol KeyboardStreamingField: AnyObject {
  /// 前に入れた分の直後にカーソルがあるままなら `text` を入れて `true` を返す。
  /// 入力欄・カーソルが変わった、入ったと確かめられないなら `false` を返す。`isFirst` なら前に入れた分はない
  func insertStreamed(_ text: String, isFirst: Bool) -> Bool
  /// まだ変わりうる部分を、前に入れた分の後ろに未確定の文字として出す。出ていれば差し替え、空なら消す。
  /// 入力欄・カーソルが変わっていれば何もせず `false` を返す
  func showProvisional(_ text: String) -> Bool
  /// 出している未確定の文字を消し、消えたことが入力欄に反映されるまで少し待つ。出していなければ何もせず `true`。
  /// 入力欄が変わっていた・消えたと確かめられない（アプリが確定したなど）ときは `false` を返す
  func clearProvisional() async -> Bool
  /// 前に入れた分（未確定の文字を出していればその分）の直後にカーソルがあるままか（続けて入れてよいか）
  func canContinueStreaming() -> Bool
}
