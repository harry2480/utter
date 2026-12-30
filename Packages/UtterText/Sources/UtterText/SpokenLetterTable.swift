/// 英字の読みと英字の組み込みの対応表（TXT-05）。
///
/// 表記ゆれ（エー・エイ、ディー・デー など）は、STT が返しうる書き方を別の読みとして並べる。
/// いつ変えるかの規則は `SpokenLetterConverter` を参照。
public enum SpokenLetterTable {
  /// 英字（大文字）ごとの読み
  public static let readings: [Character: [String]] = [
    "A": ["エー", "エイ"],
    "B": ["ビー"],
    "C": ["シー"],
    "D": ["ディー", "デー"],
    "E": ["イー"],
    "F": ["エフ"],
    "G": ["ジー", "ジイ"],
    "H": ["エイチ", "エッチ"],
    "I": ["アイ"],
    "J": ["ジェー", "ジェイ"],
    "K": ["ケー", "ケイ"],
    "L": ["エル"],
    "M": ["エム"],
    "N": ["エヌ"],
    "O": ["オー"],
    "P": ["ピー"],
    "Q": ["キュー"],
    "R": ["アール"],
    "S": ["エス"],
    "T": ["ティー", "テー"],
    "U": ["ユー"],
    "V": ["ブイ", "ヴィ"],
    "W": ["ダブリュー", "ダブリュ"],
    "X": ["エックス"],
    "Y": ["ワイ"],
    "Z": ["ゼット", "ズィー", "ゼッド"],
  ]

  /// 英字の読みに分解できても、語のまま残すカタカナの語
  public static let keptWords: Set<String> = ["エイエイオー"]

  /// 読みが2文字だけでも英字にする語。ほかの意味で使わない略語だけを入れる
  public static let shortWords: Set<String> = ["ユーアイ"]

  /// 読みと英字。長い読みから順に並べる（最長一致で分解するため）
  static let entries: [(reading: [Character], letter: Character)] =
    readings
    .flatMap { letter, readings in readings.map { (reading: Array($0), letter: letter) } }
    .sorted {
      $0.reading.count != $1.reading.count
        ? $0.reading.count > $1.reading.count : $0.letter < $1.letter
    }

  /// カタカナの並び全体を英字の読みに分解した英字（大文字）。分解できなければ `nil`。
  ///
  /// 各位置で長い読みから試し、残りを分解できなければ短い読みに戻る（「エイチ」と「エイ」+「チ」）。
  static func letters(in characters: ArraySlice<Character>) -> [Character]? {
    guard !characters.isEmpty else { return nil }
    let characters = Array(characters)
    // 位置ごとに、そこから先を分解できないと分かった印
    var failed = [Bool](repeating: false, count: characters.count)

    func decompose(from position: Int) -> [Character]? {
      if position == characters.count { return [] }
      if failed[position] { return nil }
      for entry in entries {
        let end = position + entry.reading.count
        guard end <= characters.count, characters[position..<end].elementsEqual(entry.reading)
        else { continue }
        if let rest = decompose(from: end) {
          return [entry.letter] + rest
        }
      }
      failed[position] = true
      return nil
    }
    return decompose(from: 0)
  }
}
