import SwiftUI
import UtterCore

/// ペット画面の「たまご」（PET-07）。温めているたまごをかえし、新しいたまごを手に入れる
struct PetEggSection: View {
  let model: PetGrowthModel
  let progress: PetEggProgress
  /// ポイントと交換してよいかを確かめているたまご
  @State private var pendingExchange: PetEggKind?

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(title: "たまご", subtitle: "ペットを表示している間の音声入力で温まります。日数と回数も、表示している間だけ数えます")
      if let notice {
        Text(notice)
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
    .onChange(of: model.eggNotice) {
      if let notice { AccessibilityNotification.Announcement(notice).post() }
    }
    .confirmationDialog(
      pendingExchange.map { "\($0.displayName)と交換しますか？" } ?? "",
      isPresented: Binding(
        get: { pendingExchange != nil }, set: { if !$0 { pendingExchange = nil } }),
      presenting: pendingExchange
    ) { kind in
      Button("交換する") { Task { await model.obtainEgg(kind) } }
    } message: { kind in
      if case .points(let price) = kind.source {
        Text("\(price.formatted()) ポイントを使います。交換した後は元に戻せません")
      }
    }
  }

  private var notice: String? {
    switch model.eggNotice {
    case .obtained(let kind): "\(kind.displayName)を手に入れました"
    case .hatched(let petID): "\(PetKind(id: petID).displayName)が生まれました。下の「ペット」から選べます"
    case nil: nil
    }
  }

  /// ポイントと交換するたまごは、押し間違えで減らさないよう先に確かめる
  private func obtain(_ kind: PetEggKind) {
    if case .points = kind.source {
      pendingExchange = kind
    } else {
      Task { await model.obtainEgg(kind) }
    }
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
          Button(kind.obtainTitle) { obtain(kind) }
            .disabled(!progress.canObtain(kind))
            .accessibilityLabel("\(kind.displayName)、\(kind.obtainTitle)")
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
    if case .points = source { "交換する…" } else { "もらう" }
  }
}
