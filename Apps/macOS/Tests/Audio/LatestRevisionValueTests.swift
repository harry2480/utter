import Testing
import UtterCore

struct LatestRevisionValueTests {
  @Test("REC-07: 入力感度の変更が逆順で届いても、最後の変更の値を使う")
  func ignoresStaleValue() {
    var sensitivity = LatestRevisionValue(InputSensitivity.standard)

    let appliedNewer = sensitivity.apply(.maximum, revision: 2)
    let appliedOlder = sensitivity.apply(.high, revision: 1)

    #expect(appliedNewer)
    #expect(!appliedOlder)

    #expect(sensitivity.value == .maximum)
  }

  @Test("REC-07: 入力感度の変更が順に届けば、そのまま使う")
  func appliesInOrder() {
    var sensitivity = LatestRevisionValue(InputSensitivity.standard)

    sensitivity.apply(.high, revision: 1)
    sensitivity.apply(.maximum, revision: 2)
    sensitivity.apply(.standard, revision: 3)

    #expect(sensitivity.value == .standard)
  }
}
