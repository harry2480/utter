import Testing
import UtterText

/// 話した記号の名前の変換の評価（AC-21, TXT-05, #288）。
///
/// Local Basic の経路（`SpokenSymbolConverter` の後に、変えた語を保護して `BasicFormatter.natural`）で、
/// 記号にすべき発話が正解どおりになる件数（正答率）と、語のまま残すべき発話が変換で変わった件数（誤変換）を数える。
/// 結果は docs/精度評価.md の「話した記号の名前の評価セット」に記録する。
struct SpokenSymbolEvaluationTests {
  /// 規則で正解にできないと分かっている発話。正解できるようになったらテストが失敗して知らせる
  private static let knownFailures: Set<String> = ["ST04"]

  private static func output(
    _ sample: SpokenSymbolSample, settings: SpokenSymbolSettings = SpokenSymbolSettings()
  ) -> (converted: String, refined: String) {
    let converted = SpokenSymbolConverter(
      settings: settings, options: .init(preservesCommands: sample.command)
    ).convert(sample.utterance)
    let formatter = BasicFormatter(
      dictionaryTerms: converted.protectedTerms,
      options: .init(addsSentenceEnd: !sample.command, preservesCommands: sample.command))
    return (converted.text, formatter.natural(converted.text))
  }

  private static func failures(
    _ samples: [SpokenSymbolSample] = SpokenSymbolEvaluationSet.samples
  ) -> Set<String> {
    Set(
      samples.filter { $0.expected != nil && output($0).refined != $0.expected }.map(\.id))
  }

  private static func falseConversions(
    _ samples: [SpokenSymbolSample] = SpokenSymbolEvaluationSet.samples
  ) -> Set<String> {
    Set(
      samples.filter { $0.expected == nil && output($0).converted != $0.utterance }.map(\.id))
  }

  @Test("AC-21: 記号にすべき発話の正答率と、語のまま残すべき発話の誤変換の件数")
  func accuracyAndFalseConversions() {
    let samples = SpokenSymbolEvaluationSet.samples
    let converts = samples.filter { $0.expected != nil }

    #expect(converts.count == 47)
    #expect(samples.count - converts.count == 33)
    #expect(Self.failures() == Self.knownFailures)
    #expect(Self.falseConversions().isEmpty)
  }
}
