import SwiftUI
import UtterCore
import UtterPersistence

/// ペット画面の「図鑑」（PET-07）。出会った種類の一覧と、選んだ種類の段階ごとの姿を出す
struct PetDexSection: View {
  let dex: PetDex

  @State private var selected: PetKind

  /// - Parameter initialKind: 開いたときに姿を出す種類
  init(dex: PetDex, initialKind: PetKind) {
    self.dex = dex
    _selected = State(initialValue: initialKind)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: UtterSpacing.medium) {
      UtterSectionHeader(
        title: "図鑑",
        subtitle: "出会った種類 \(dex.metCount) / \(dex.entries.count)・"
          + "見た姿 \(dex.lookCount) / \(dex.totalLookCount)"
      )
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 96), spacing: UtterSpacing.small)],
        spacing: UtterSpacing.small
      ) {
        ForEach(dex.entries) { card($0) }
      }
      if let entry = dex.entries.first(where: { $0.kind == selected }) { detail(entry) }
    }
  }

  private func card(_ entry: PetDex.Entry) -> some View {
    let isSelected = entry.kind == selected
    let shape = RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
    return Button {
      selected = entry.kind
    } label: {
      VStack(spacing: UtterSpacing.extraSmall) {
        PetDexFigure(kind: entry.kind, look: nil, isShown: entry.isMet, size: 40)
        Text(entry.title)
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowText)
      }
      .padding(UtterSpacing.small)
      .frame(maxWidth: .infinity)
      .background(UtterTheme.windowCard, in: shape)
      .overlay(
        shape.strokeBorder(
          isSelected ? UtterTheme.windowAccent : UtterTheme.windowStroke,
          lineWidth: isSelected ? 2 : 1)
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(entry.isMet ? entry.title : "まだ出会っていないペット。\(entry.hint)")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func detail(_ entry: PetDex.Entry) -> some View {
    UtterCard {
      UtterSettingRow(title: entry.title, detail: entry.hint)
      HStack(alignment: .top, spacing: UtterSpacing.small) {
        ForEach(PetStage.allCases, id: \.self) { stage in
          let look = entry.looks.first { $0.stage == stage }
          VStack(spacing: UtterSpacing.extraSmall) {
            PetDexFigure(
              kind: entry.kind, look: look ?? PetLook(stage: stage, finalForm: nil),
              isShown: look != nil, size: PetSize.medium.points)
            Text(look.map(entry.kind.formName) ?? "？？？")
              .foregroundStyle(UtterTheme.windowText)
            Text(stage.displayName)
              .foregroundStyle(UtterTheme.windowSecondaryText)
          }
          .font(UtterTypography.caption)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(stage.displayName)
          .accessibilityValue(look.map(entry.kind.formName) ?? "まだ見ていません")
        }
      }
      .padding(.vertical, UtterSpacing.small)
    }
  }
}

extension PetDex.Entry {
  /// 出会うまでは名前を伏せる
  fileprivate var title: String { isMet ? kind.displayName : "？？？" }

  fileprivate var hint: String {
    if !isMet, let egg = PetEggKind(hatching: kind.rawValue) {
      return "\(egg.displayName)から生まれます"
    }
    guard !looks.isEmpty else { return "このペットを選んで音声入力をすると、姿が増えます" }
    return "見た姿 \(looks.count) / \(PetStage.allCases.count)"
  }
}

/// 図鑑の絵。まだ見ていないものは影だけを出す
private struct PetDexFigure: View {
  let kind: PetKind
  let look: PetLook?
  let isShown: Bool
  let size: Double

  var body: some View {
    let figure = PetFigureView(
      kind: kind, expression: PetAppearance(mood: .idle, reduceMotion: true).expression, look: look)
    ZStack {
      if isShown {
        figure
      } else {
        UtterTheme.windowStroke.mask { figure }
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

#Preview("図鑑") {
  PetDexSection(
    dex: PetDex(records: [
      PetKind.cat.rawValue: PetGrowthRecord(
        growth: PetGrowth(level: 12, experience: 0, bond: 40, stage: .mature, finalForm: nil))
    ]), initialKind: .cat
  )
  .padding(UtterSpacing.extraLarge)
  .frame(width: 640)
  .utterWindowRoot()
}
