import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UtterCore
import UtterPersistence

/// 本体ウィンドウの「ペット」画面（PET-01, PET-02, PET-03, #319, #332）。
/// 表示のオン・オフ、ペットの選択（自作のペットの取り込み・削除, #323）、状態ごとのようす、大きさ、表示する場所と録音中と処理中だけ表示するか
struct PetScreen: View {
  let model: PetScreenModel
  let growth: PetGrowthModel
  /// 削除を確かめている自作のペット
  @State private var pendingDeletion: CustomPetID?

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

      PetGrowthSection(model: growth, isPetEnabled: state.isEnabled)

      if case .loaded(let snapshot) = growth.state {
        PetSeasonSection(model: growth, snapshot: snapshot)
        PetGoalSection(model: growth, snapshot: snapshot)
        PetItemSection(model: growth, snapshot: snapshot)
        PetEggSection(model: growth, progress: snapshot.eggs)
        PetRoomSection(
          model: growth, snapshot: snapshot, customPets: model.customPets,
          customName: { model.customPetName($0) })
        if let activity = snapshot.activity {
          PetActivitySection(activity: activity, totals: snapshot.items)
        }
        PetDiarySection(
          days: snapshot.diary, pet: snapshot.cardPet, customPets: model.customPets,
          customName: { model.customPetName($0) })
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(title: "ペット", subtitle: "表示するペットを選びます")
        PetChoiceGrid(
          kinds: PetKind.selectable(metPetIDs: growth.metPetIDs, selected: state.kind),
          customPets: model.customPets,
          selectedKind: state.selectedKind(customPets: model.customPets),
          selectedCustom: state.selectedCustom(customPets: model.customPets),
          canCreate: model.canUseCustomPets,
          isImporting: model.isImporting,
          name: { model.customPetName($0) },
          selectKind: { model.select($0) },
          selectCustom: { model.selectCustom($0) },
          delete: { pendingDeletion = $0 },
          create: chooseImage)
        if model.canUseCustomPets {
          Text(
            "「自分で作る」で選んだ画像は、この Mac の中だけに保存し、送信しません。記念カードを書き出すと、カードの絵に入ります。"
              + "PNG か JPEG（\(CustomPetImageLimits.maximumFileBytes / 1_000_000) MB まで）を選べます"
          )
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowSecondaryText)
        }
        if let error = model.customPetError {
          Text(error)
            .font(UtterTypography.caption)
            .foregroundStyle(UtterTheme.windowWarning)
            .padding(UtterSpacing.small)
            .background(
              UtterTheme.windowWarningFill,
              in: RoundedRectangle(cornerRadius: UtterCornerRadius.row, style: .continuous))
        }
      }
      .confirmationDialog(
        pendingDeletion.map { "\(model.customPetName($0))を削除しますか？" } ?? "",
        isPresented: Binding(
          get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
        presenting: pendingDeletion
      ) { id in
        Button("削除", role: .destructive) { model.deleteCustom(id) }
      } message: { _ in
        Text("取り込んだ画像はこの Mac から消え、元に戻せません。選んでいたときは、ねこに戻ります")
      }

      if case .loaded(let snapshot) = growth.state {
        PetDexSection(dex: PetDex(records: snapshot.records), initialKind: state.kind)
      }

      VStack(alignment: .leading, spacing: UtterSpacing.medium) {
        UtterSectionHeader(
          title: "ようす", subtitle: "ペットを押すと、なでて喜ばせられます。下の切り替えで、状態ごとの表情と動きも確かめられます（どちらも記録や設定には残しません）")
        PetMoodPreview(
          kind: state.kind, custom: state.selectedCustom(customPets: model.customPets),
          name: state.selectedCustom(customPets: model.customPets).map { model.customPetName($0) },
          size: state.size, mood: state.previewMood, look: growth.look(for: state.petID)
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
    // 開いたとき・ペットを選び直したときに、そのペットの育ち具合を読む
    .task(id: state.petID) { await growth.reload() }
    // 開いたまま日付が変わったら、「今日の音声入力」を新しい日の量にする
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      Task { await growth.reload() }
    }
    // 取り込みはパネルを閉じた後に終わるため、失敗を VoiceOver でも知らせる
    // 同じ文言の失敗が続いても読み上げ直すよう、失敗の回数の変化で知らせる
    .onChange(of: model.customPetErrorCount) {
      if let error = model.customPetError {
        AccessibilityNotification.Announcement(error).post()
      }
    }
  }

  /// 「自分で作る」。ペットにする画像を選ばせて取り込む。選べるのは利用者が選んだファイルだけ
  private func chooseImage() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = "ペットにする画像（PNG・JPEG）を選んでください"
    panel.prompt = "取り込む"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    Task { await model.importCustomPet(from: url) }
  }
}

/// ペットの一覧（組み込みのペット・自作のペット・「自分で作る」）。選んでいるものは枠の色と太さ、チェックの印で分かる（色だけに頼らない）。
/// 一覧のペットは待機中の顔で止めておき、動きは下のプレビューの1匹だけで見せる
private struct PetChoiceGrid: View {
  let kinds: [PetKind]
  let customPets: [CustomPetID]
  let selectedKind: PetKind?
  let selectedCustom: CustomPetID?
  /// 自作のペットを扱えるか。扱えなければ「自分で作る…」を出さない
  let canCreate: Bool
  /// 取り込み中は「自分で作る…」を押せなくする
  let isImporting: Bool
  let name: (CustomPetID) -> String
  let selectKind: (PetKind) -> Void
  let selectCustom: (CustomPetID) -> Void
  let delete: (CustomPetID) -> Void
  let create: () -> Void

  var body: some View {
    // ウィンドウが狭いときは折り返し、名前を省略しない
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 120), spacing: UtterSpacing.medium)],
      spacing: UtterSpacing.medium
    ) {
      ForEach(kinds, id: \.self) { kind in
        PetChoiceCard(title: kind.displayName, isSelected: kind == selectedKind) {
          selectKind(kind)
        } artwork: {
          PetView(kind: kind, mood: .idle, size: PetSize.medium.points)
        }
      }
      ForEach(customPets, id: \.self) { id in
        PetChoiceCard(title: name(id), isSelected: id == selectedCustom) {
          selectCustom(id)
        } artwork: {
          PetView(kind: .cat, mood: .idle, size: PetSize.medium.points, custom: id)
        }
        // 選ぶボタンの中にボタンを入れず、角に重ねる
        .overlay(alignment: .topTrailing) {
          Button {
            delete(id)
          } label: {
            Image(systemName: "trash")
              .padding(UtterSpacing.small)
          }
          .buttonStyle(.borderless)
          .help("削除")
          .accessibilityLabel("\(name(id))を削除")
        }
        .contextMenu {
          Button("削除…", role: .destructive) { delete(id) }
        }
      }
      if canCreate {
        PetChoiceCard(
          title: isImporting ? "取り込み中…" : "自分で作る…", isSelected: false, action: create
        ) {
          Image(systemName: "plus.circle")
            .font(.system(size: PetSize.medium.points * 0.6))
            .foregroundStyle(UtterTheme.windowAccent)
            .frame(width: PetSize.medium.points, height: PetSize.medium.points)
        }
        .disabled(isImporting)
      }
    }
  }
}

/// 一覧の1枚。押すと選ぶ
private struct PetChoiceCard<Artwork: View>: View {
  let title: String
  let isSelected: Bool
  let action: () -> Void
  @ViewBuilder let artwork: () -> Artwork

  var body: some View {
    Button(action: action) {
      VStack(spacing: UtterSpacing.small) {
        artwork()
        HStack(spacing: UtterSpacing.extraSmall) {
          if isSelected {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(UtterTheme.windowAccent)
          }
          Text(title)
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
    .accessibilityLabel(title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// 状態ごとのようす。選んでいるペットを選んでいる大きさで出し、状態を切り替える
private struct PetMoodPreview: View {
  let kind: PetKind
  /// 自作のペット（#333）
  let custom: CustomPetID?
  /// 自作のペットの名前（#323）。組み込みのペットなら nil
  let name: String?
  let size: PetSize
  let mood: PetMood
  /// 段階ごとの見た目（PET-06）
  let look: PetLook?
  let preview: (PetMood) -> Void

  /// なでた回数。動きをはじめから出すのに使い、保存しない
  @State private var strokeCount = 0
  /// なでられて喜んでいる間か
  @State private var isStroked = false

  /// 組み込みのペットの、今の姿の名前
  private var figureName: String { look.map(kind.formName) ?? kind.displayName }

  /// 自作のペットは自作のペットの名前で呼び、組み込みのペットの名前で呼ばない
  private var petName: String { name ?? (custom == nil ? figureName : "自作のペット") }

  private var strokedMessage: String { "\(petName)がよろこんでいます" }

  var body: some View {
    UtterCard {
      VStack(spacing: UtterSpacing.large) {
        // 大きさを変えても下の切り替えが動かないよう、大の大きさの場所を取る
        Button(action: stroke) {
          PetView(
            kind: kind, mood: isStroked ? .done : mood, size: size.points, custom: custom,
            look: look
          )
          // 続けて押したときも、動きをはじめから出す
          .id(strokeCount)
          .frame(height: PetSize.large.points * 1.4)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("なでる")
        // PetView は読み上げから外しているため、ボタンにラベルを付ける
        .accessibilityLabel("\(petName)、\(size.displayName)、\(mood.previewTitle)")
        .task(id: strokeCount) {
          guard isStroked else { return }
          try? await Task.sleep(for: .seconds(2))
          if !Task.isCancelled { isStroked = false }
        }
        // 状態やペットを切り替えたら、すぐに選んだほうを見せる
        .onChange(of: mood) { isStroked = false }
        .onChange(of: petName) { isStroked = false }
        // 出し入れで下の切り替えが動かないよう、いつも場所を取る
        Label(strokedMessage, systemImage: "heart.fill")
          .font(UtterTypography.caption)
          .foregroundStyle(UtterTheme.windowText)
          .opacity(isStroked ? 1 : 0)
          .accessibilityHidden(true)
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

  /// なでる。喜ぶようすを少しの間だけ出し、育ち具合には影響しない（PET-05）
  private func stroke() {
    isStroked = true
    strokeCount += 1
    AccessibilityNotification.Announcement(strokedMessage).post()
  }
}

#Preview("ペット画面") {
  let defaults = UserDefaults(suiteName: "utter-pet-screen-preview") ?? .standard
  ScrollView {
    PetScreen(
      model: PetScreenModel(store: AppSettingsStore(defaults: defaults)),
      growth: PetGrowthModel(
        settings: { AppSettings() },
        openStore: { PetGrowthStore(database: try UtterDatabase.inMemory()) }, calendar: .current)
    )
    .padding(UtterSpacing.extraLarge)
  }
  .frame(width: 640, height: 720)
  .utterWindowRoot()
}
