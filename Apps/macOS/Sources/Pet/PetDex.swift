import UtterCore
import UtterPersistence

/// ペットの図鑑（PET-07）。育成の記録から、出会った種類と見た姿を決める
struct PetDex: Equatable, Sendable {
  /// 図鑑の1種類
  struct Entry: Equatable, Sendable, Identifiable {
    let kind: PetKind
    /// 名前と絵を出すか。最初から選べるペットは、育てる前から出す
    let isMet: Bool
    /// これまでに育った段階と、その姿。古い順。まだ育てていなければ空
    let looks: [PetLook]

    var id: PetKind { kind }
  }

  let entries: [Entry]

  init(records: [String: PetGrowthRecord]) {
    entries = PetKind.allCases.map { kind in
      let record = records[kind.rawValue]
      let looks = PetStage.allCases.filter { stage in
        record.map { stage <= $0.growth.stage } ?? false
      }.map { PetLook(stage: $0, finalForm: $0 == .final ? record?.growth.finalForm : nil) }
      return Entry(
        kind: kind, isMet: record != nil || PetEggKind(hatching: kind.rawValue) == nil, looks: looks
      )
    }
  }

  var metCount: Int { entries.filter(\.isMet).count }
  /// 見た姿の数
  var lookCount: Int { entries.map(\.looks.count).reduce(0, +) }
  /// 全部の姿の数。最終進化は2つの姿のどちらか1つにしかならないため、1つと数える
  var totalLookCount: Int { entries.count * PetStage.allCases.count }
}
