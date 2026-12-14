import UtterAI
import UtterPersistence

// キーフレーズ（TRN-15）と、翻訳の履歴（TRN-12）に保存する形の行き来。品詞は翻訳の識別子（rawValue）で保存する

extension TranslationKeyPhrase {
  /// 履歴から開き直す。意味がない・語が空の（壊れた）ものは `nil`（出さない）。知らない品詞は「その他」にする
  init?(history entry: TranslationHistoryEntry.KeyPhrase) {
    let meanings = entry.meanings.map {
      Meaning(
        partOfSpeech: TranslationPartOfSpeech(rawValue: $0.partOfSpeech) ?? .other, text: $0.text)
    }
    guard !entry.phrase.isEmpty, !meanings.isEmpty else { return nil }
    self.init(
      phrase: entry.phrase, isFrequent: entry.isFrequent, pronunciation: entry.pronunciation,
      meanings: meanings,
      example: entry.example.map { Example(sentence: $0.sentence, translation: $0.translation) },
      synonyms: entry.synonyms)
  }

  /// 履歴に保存する形
  var historyEntry: TranslationHistoryEntry.KeyPhrase {
    TranslationHistoryEntry.KeyPhrase(
      phrase: phrase, isFrequent: isFrequent, pronunciation: pronunciation,
      meanings: meanings.map { .init(partOfSpeech: $0.partOfSpeech.rawValue, text: $0.text) },
      example: example.map { .init(sentence: $0.sentence, translation: $0.translation) },
      synonyms: synonyms)
  }
}
