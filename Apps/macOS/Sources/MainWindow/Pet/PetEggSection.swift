import SwiftUI
import UtterCore

/// ペット画面の「たまご」（PET-07）。温めているたまごをかえし、新しいたまごを手に入れる
struct PetEggSection: View {
  let model: PetGrowthModel
  let progress: PetEggProgress

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(title: "たまご", subtitle: "ペットを表示している間の音声入力で温まり、新しいペットが生まれます")
      if let hatched {
        Text(hatched)
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowText)
      }
      if !progress.eggs.isEmpty {
        UtterCard {
          ForEach(progress.eggs) { egg in
            if egg.id != progress.eggs.first?.id { UtterCardDivider() }
            eggRow(egg)
          }
        }
      }
      UtterCard {
        ForEach(PetEggKind.allCases, id: \.self) { kind in
          if kind != PetEggKind.allCases.first { UtterCardDivider() }
          kindRow(kind)
        }
      }
    }
    // 離れた場所に文が増えるだけなので、VoiceOver では読み上げる
    .onChange(of: model.hatchedPetID) {
      if let hatched { AccessibilityNotification.Announcement(hatched).post() }
    }
  }

  private var hatched: String? {
    model.hatchedPetID.map { "\(PetKind(id: $0).displayName)が生まれました。下の「ペット」から選べます" }
  }

  /// 温めているたまご
  private func eggRow(_ egg: PetEgg) -> some View {
    HStack(spacing: UtterSpacing.medium) {
      PetEggView(kind: egg.kind, size: 40)
      UtterSettingRow(
        title: egg.kind.displayName,
        detail: egg.canHatch
          ? "いつでもかえせます" : "あと \(egg.kind.requiredInputs - egg.inputCount) 回の音声入力でかえります"
      ) {
        Button("かえす") { Task { await model.hatch(egg) } }
          .disabled(!egg.canHatch)
          .accessibilityLabel("\(egg.kind.displayName)をかえす")
      }
    }
  }

  /// 手に入れられるたまごの種類
  private func kindRow(_ kind: PetEggKind) -> some View {
    HStack(spacing: UtterSpacing.medium) {
      PetEggView(kind: kind, size: 40)
      UtterSettingRow(title: kind.displayName, detail: detail(kind)) {
        if progress.hasRemaining(kind) {
          Button(kind.obtainTitle) { Task { await model.obtainEgg(kind) } }
            .disabled(!progress.canObtain(kind))
            .accessibilityLabel("\(kind.displayName)を\(kind.obtainTitle)")
        }
      }
    }
  }

  private func detail(_ kind: PetEggKind) -> String {
    guard progress.hasRemaining(kind) else {
      return progress.nextPetID(from: kind) == nil
        ? "生まれるペットの全部に出会いました" : "生まれるペットの分は、もう温めています"
    }
    let hatching = "\(kind.requiredInputs) 回の音声入力でかえります"
    return switch kind.source {
    case .points(let price):
      "\(price.formatted()) ポイントと交換（今は \(progress.points.formatted())）。\(hatching)"
    case .days(let count):
      "音声入力をした日が \(count.formatted()) 日になるともらえます（今は \(progress.dayCount.formatted()) 日）。\(hatching)"
    case .inputs(let count):
      "音声入力が \(count.formatted()) 回になるともらえます（今は \(progress.inputCount.formatted()) 回）。\(hatching)"
    }
  }
}

extension PetEggKind {
  /// 手に入れるボタンの名前
  fileprivate var obtainTitle: String {
    if case .points = source { "交換する" } else { "もらう" }
  }
}
