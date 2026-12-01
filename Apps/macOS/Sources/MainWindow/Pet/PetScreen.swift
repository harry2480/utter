import SwiftUI
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「ペット」画面（PET-01, PET-02, PET-03, #319, #332）。
/// 表示のオン・オフ、ペットの選択、状態ごとのようす、大きさ、表示する場所と録音中と処理中だけ表示するか
struct PetScreen: View {
  let model: PetScreenModel

  var body: some View {
    let state = model.state
    VStack(alignment: .leading, spacing: UtterSpacing.extraLarge) {
      VStack(alignment: .leading, spacing: UtterSpacing.small) {
        UtterCard {
          UtterToggleRow(
            title: "ペットを表示する", detail: "録音の状態に合わせて表情が変わります",
            isOn: Binding(get: { model.state.isEnabled }, set: { model.setEnabled($0) }))
        }
        if model.saveFailed {
          Text("設定を保存できませんでした。もう一度変えてください")
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowWarning)
            .padding(UtterSpacing.small)
            .background(
              UtterTheme.windowWarningFill,
              in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
        }
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "ペット", subtitle: "表示するペットを選びます")
        PetChoiceGrid(selection: state.kind) { model.select($0) }
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "ようす", subtitle: "状態を切り替えて、表情と動きを確かめられます（設定には保存しません）")
        PetMoodPreview(
          kind: state.kind, custom: CustomPetID(rawValue: state.petID), size: state.size,
          mood: state.previewMood
        ) {
          model.preview($0)
        }
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "大きさ")
        UtterCard {
          UtterSettingRow(title: "ペットの大きさ", detail: "HUD の横と画面の隅で同じ大きさになります") {
            Picker(
              "ペットの大きさ",
              selection: Binding(get: { model.state.size }, set: { model.setSize($0) })
            ) {
              ForEach(PetSize.allCases, id: \.self) { size in
                Text(size.displayName).tag(size)
              }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
          }
        }
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "表示する場所")
        UtterCard {
          UtterSettingRow(title: "置く場所", detail: "画面の隅のペットは、録音していないときも出せます") {
            Picker(
              "置く場所",
              selection: Binding(get: { model.state.placement }, set: { model.setPlacement($0) })
            ) {
              ForEach(PetPlacement.allCases, id: \.self) { placement in
                Text(placement.displayName).tag(placement)
              }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
          }
          UtterCardDivider()
          UtterToggleRow(
            title: "録音中と処理中だけ表示",
            detail: state.canChooseOnlyWhileActive
              ? "オフにすると、録音していないときも画面の隅に出します"
              : "HUD の横のペットは、いつも HUD と一緒に出ます",
            // HUD の横では HUD と一緒に出て消えるため、実際の動き（オン）を出す。保存済みの値は画面の隅に戻したときに使う
            isOn: Binding(
              get: { model.state.showsOnlyWhileActive }, set: { model.setOnlyWhileActive($0) })
          )
          .disabled(!state.canChooseOnlyWhileActive)
        }
      }
    }
    .onAppear { model.reload() }
  }
}

/// 組み込みのペットの一覧。選んでいるものは枠の色と太さ、チェックの印で分かる（色だけに頼らない）。
/// 一覧のペットは待機中の顔で止めておき、動きは下のプレビューの1匹だけで見せる
private struct PetChoiceGrid: View {
  let selection: PetKind
  let select: (PetKind) -> Void

  var body: some View {
    // ウィンドウが狭いときは折り返し、名前を省略しない
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 120), spacing: UtterSpacing.medium)],
      spacing: UtterSpacing.medium
    ) {
      ForEach(PetKind.allCases, id: \.self) { kind in
        let isSelected = kind == selection
        Button {
          select(kind)
        } label: {
          VStack(spacing: UtterSpacing.small) {
            PetView(kind: kind, mood: .idle, size: PetSize.medium.points)
            HStack(spacing: UtterSpacing.extraSmall) {
              if isSelected {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(UtterTheme.windowAccent)
              }
              Text(kind.displayName)
                .font(UtterTypography.rowTitle)
                .foregroundStyle(UtterTheme.windowText)
            }
          }
          .padding(UtterSpacing.medium)
          .frame(maxWidth: .infinity)
          .background(
            UtterTheme.windowCard,
            in: RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous)
              .strokeBorder(
                isSelected ? UtterTheme.windowAccent : UtterTheme.windowStroke,
                lineWidth: isSelected ? 2 : 1)
          )
          .contentShape(RoundedRectangle(cornerRadius: UtterCornerRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
  }
}

/// 状態ごとのようす。選んでいるペットを選んでいる大きさで出し、状態を切り替える
private struct PetMoodPreview: View {
  let kind: PetKind
  /// 自作のペット（#333）。一覧からの選択と名前の表示は #323
  let custom: CustomPetID?
  let size: PetSize
  let mood: PetMood
  let preview: (PetMood) -> Void

  var body: some View {
    UtterCard {
      VStack(spacing: UtterSpacing.large) {
        // 大きさを変えても下の切り替えが動かないよう、大の大きさの場所を取る
        PetView(kind: kind, mood: mood, size: size.points, custom: custom)
          .frame(height: PetSize.large.points * 1.4)
          // PetView は読み上げから外しているため、包んだ要素にラベルを付ける
          .accessibilityElement(children: .ignore)
          // 自作のペットの画像を組み込みのペットの名前で読まない
          .accessibilityLabel(
            "\(custom == nil ? kind.displayName : "自作のペット")、\(size.displayName)、\(mood.previewTitle)"
          )
        Picker("状態", selection: Binding(get: { mood }, set: { preview($0) })) {
          ForEach(PetScreenState.previewMoods, id: \.self) { mood in
            Text(mood.previewTitle).tag(mood)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }
      .padding(.vertical, UtterSpacing.medium)
      .frame(maxWidth: .infinity)
    }
  }
}

#Preview("ペット画面") {
  let defaults = UserDefaults(suiteName: "utter-pet-screen-preview") ?? .standard
  ScrollView {
    PetScreen(model: PetScreenModel(store: AppSettingsStore(defaults: defaults)))
      .padding(UtterSpacing.extraLarge)
  }
  .frame(width: 640, height: 720)
  .utterWindowRoot()
}
