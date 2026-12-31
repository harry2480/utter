import SwiftUI
import UtterAI
import UtterCore
import UtterPersistence
import UtteriOSKit

/// iOS 本体アプリの画面の根（#298）。下のタブバーで、ホーム・辞書・スタイル・翻訳・設定を行き来する（使用量は設定の中, iOS-12）。
///
/// 録音はキーボードからだけ行い、本体アプリに録音のタブ・ボタンは置かない。準備（セットアップ）は、残っているときだけホームのカードから開き、
/// やり直しは設定の「準備をやり直す」から開く。起動・前面に戻ったときの読み直しと本体アプリの状態の書き出しはここで行う
struct MainTabView: View {
  enum Destination: Hashable {
    case home, dictionary, style, translation, settings
  }

  let model: RecordingSessionModel
  let home: HomeSettingsModel
  let refinementSettings: RefinementSettingsModel
  let consentSettings: ConsentSettingsModel
  let claudeAPIKeySettings: APIKeySettingsModel
  let speechEngine: SpeechEngineSelection
  /// 取得できるモデルがあるエンジンのときだけ
  let speechModel: SpeechModelSettingsModel?
  /// キーボード拡張に本体アプリの状態を伝える。App Group を設定したときだけ（#56）
  let hostAppStatus: HostAppStatusPublisher?
  /// キーボードの待機セッション。App Group を設定したときだけ（iOS-04）
  let standby: StandbyDriver?
  /// 準備の画面の状態（#200）
  let setup: SetupChecklistModel
  /// 個人署名の期限。読めなければ `nil`（警告を出さない）
  let signingExpiry: SigningExpiry?
  /// 入力履歴（iOS-HIST-03）
  let history: MainAppInputHistory
  /// 使用量と費用の統計（#297）
  let usageStatistics: UsageStatisticsModel
  /// 使用量の、音声入力の文字数の推移と過去30日の合計（#298）
  let dailyCharacterCounts: DailyCharacterCountsModel
  /// 辞書（TXT-03, #298）
  let dictionary: DictionaryScreenModel
  /// キーボードの文字入力の設定（iOS-IME-04・07, #283）
  let keyboardInput: KeyboardInputSettingsModel
  /// キーボードのカスタムタブと着せ替え（iOS-IME-06, #284）
  let keyboardCustomization: KeyboardCustomizationModel
  /// 翻訳のタブ（iTRN-01〜07）
  let translation: TranslationScreenModel
  /// 画像を翻訳（iTRN-11）の文字認識の準備
  let imageTextPreparation: TranslationImageTextPreparation
  /// 共有から翻訳（iTRN-15）の受け渡し。App Group を設定したときだけ
  let translationShare: TranslationShareHandoffStore?
  @Environment(\.scenePhase) private var scenePhase
  @State private var selection = Destination.home
  @State private var isShowingSetup = false
  /// ホームの「準備があと N つ」のカードを閉じたか。設定の「準備をやり直す」で戻す
  @AppStorage("homeSetupCardDismissed") private var setupCardDismissed = false

  /// 画像の文字認識を裏で準備する（前の準備から1日たっていなければ何もしない, iTRN-11）
  private func prepareImageText() {
    let preparation = imageTextPreparation
    Task(priority: .utility) { await preparation.prepareOnOpen() }
  }

  var body: some View {
    TabView(selection: $selection) {
      Tab("ホーム", systemImage: "house", value: Destination.home) {
        HomeTab(
          model: model, standby: standby, setup: setup, speechModel: speechModel,
          signingExpiry: signingExpiry, history: history,
          setupCardDismissed: $setupCardDismissed, openSetup: { isShowingSetup = true })
      }
      Tab("辞書", systemImage: "character.book.closed", value: Destination.dictionary) {
        DictionaryTab(model: dictionary)
      }
      Tab("スタイル", systemImage: "textformat", value: Destination.style) {
        StyleTab(home: home, onStyleChanged: { model.refinementMode = home.style })
      }
      Tab("翻訳", systemImage: "translate", value: Destination.translation) {
        TranslationTab(model: translation)
      }
      Tab("設定", systemImage: "gearshape", value: Destination.settings) {
        SettingsView(
          refinementSettings: refinementSettings, usageStatistics: usageStatistics,
          dailyCharacterCounts: dailyCharacterCounts, consentSettings: consentSettings,
          claudeAPIKeySettings: claudeAPIKeySettings, speechEngine: speechEngine,
          speechModel: speechModel, history: history, keyboardInput: keyboardInput,
          keyboardCustomization: keyboardCustomization,
          standby: standby,
          isRecording: !model.canStartRecording, signingExpiry: signingExpiry,
          translation: translation, translationSharingAvailable: translationShare != nil,
          restartSetup: {
            setupCardDismissed = false
            isShowingSetup = true
          })
      }
    }
    .tint(Color.utterAccent)
    .sheet(
      isPresented: $isShowingSetup,
      onDismiss: {
        // 一度閉じたら、次の起動からは自動では出さない
        setup.dismiss()
        reloadHome()
        // マイクの許可・モデルの取得の後の状態をキーボード拡張に伝える（iAC-07）
        Task { await hostAppStatus?.publish() }
      }
    ) {
      SetupView(
        setup: setup, home: home, refinementSettings: refinementSettings,
        speechEngine: speechEngine, speechModel: speechModel, signingExpiry: signingExpiry)
    }
    // 共有から翻訳で文・画像を受け取ったら、翻訳のタブを開く（iTRN-15）。画面が出る前に受け取った分も見る
    .onChange(of: translation.sharedArrival, initial: true) { _, arrival in
      if arrival > 0 { selection = .translation }
    }
    .onChange(of: selection) { _, destination in
      if destination == .translation { prepareImageText() }
      // 設定で変えた整形先・同意・処理系を、ほかのタブとキーボード拡張の案内に反映する（iAC-07）
      if destination != .settings {
        reloadHome()
        Task { await hostAppStatus?.publish() }
      }
    }
    .task {
      // 初めて使うときは、準備の画面を出す（#200）
      if setup.presentsOnLaunch {
        isShowingSetup = true
      }
      // 冷えた状態から開いたとき（scenePhase の変化がないとき）も、期限内の共有の受け渡しを入れる（iTRN-15）
      if let handoff = translationShare?.takeLatest(now: Date()) {
        // 画像の文字の読み取りで、この後の準備を待たせない
        Task { await translation.receiveShared(handoff) }
      }
      await model.prepareResults()
      // 起動時に本体アプリの状態を書く（iAC-07）
      await hostAppStatus?.publish()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .inactive || phase == .background {
        // 設定のタブで変えた同意・API キー・処理系を、ほかのアプリでキーボードを使う前に伝える（iAC-07）
        Task { await hostAppStatus?.publish() }
      }
      if phase == .active {
        // 翻訳のタブを開いたまま戻ったとき
        if selection == .translation { prepareImageText() }
        // 共有拡張から開けなかったとき（利用者が自分で開いたとき）も、期限内の受け渡しを翻訳のタブに入れる（iTRN-15）
        if let handoff = translationShare?.takeLatest(now: Date()) {
          Task { await translation.receiveShared(handoff) }
        }
        reloadHome()
        Task { await model.prepareResults() }
        Task { await setup.refresh() }
        // 設定アプリで権限を変えて戻ったときを含め、前面に来るたびに書き直す（iAC-07）
        Task { await hostAppStatus?.publish() }
        // キーボードに出す最近の履歴も書き直す（前の書き出しに失敗していても直す, iOS-HIST-04）
        history.refreshKeyboardHistory()
      }
    }
    .onChange(of: speechModel?.availability) {
      // モデルの取得状態が変わったら書き直す
      Task { await hostAppStatus?.publish() }
    }
    .onChange(of: model.isRecording) { _, isRecording in
      // 話している間に自動ロックで録音が止まらないようにする。録音していないときは元に戻す
      UIApplication.shared.isIdleTimerDisabled = isRecording
    }
  }

  /// 保存済みの設定を読み直し、文体を次の録音に使う
  private func reloadHome() {
    home.reload()
    model.refinementMode = home.style
  }
}

/// ホームのタブ（#298）。待機の状態、準備が残っているときのカード、まだ入れていない文章、履歴（オンのとき、日付ごと）
struct HomeTab: View {
  let model: RecordingSessionModel
  let standby: StandbyDriver?
  let setup: SetupChecklistModel
  let speechModel: SpeechModelSettingsModel?
  let signingExpiry: SigningExpiry?
  let history: MainAppInputHistory
  @Binding var setupCardDismissed: Bool
  let openSetup: () -> Void
  @State private var editing: EditingTarget?
  /// 履歴を読み直すきっかけ
  @State private var historyReload = 0
  @Environment(\.scenePhase) private var scenePhase

  /// 直す結果
  struct EditingTarget: Identifiable {
    let sessionID: SessionID
    var id: SessionID { sessionID }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let signingWarning {
            Text(signingWarning.message)
              .font(.system(size: 15, weight: .bold))
              .foregroundStyle(Color.utterWarningText)
              .utterCard()
              .background(
                Color.utterWarningFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          }
          if let standby {
            StandbySection(driver: standby, isRecording: !model.canStartRecording, part: .status)
          } else {
            Text("キーボードと結果を共有する設定（App Group）がないビルドのため、キーボードから録音できません。")
              .font(.system(size: 15))
              .foregroundStyle(Color.utterSecondary)
              .utterCard()
          }
          if !setupCardDismissed, let remaining = remainingSetupSteps, !remaining.isEmpty {
            setupCard(remaining)
          }
          noticesCard
          unsentSection
          HomeHistorySection(history: history, reloadToken: historyReload)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 34)
      }
      .background(Color.utterBackground)
      .navigationTitle("ホーム")
      .refreshable {
        await model.refreshResults()
        historyReload += 1
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { historyReload += 1 }
      }
      .onChange(of: model.phase) { _, phase in
        // 待機の録音を保存し終えたら、履歴を読み直す
        if phase == .idle { historyReload += 1 }
      }
      .sheet(item: $editing) { target in
        // 本体アプリで直す。元のアプリに戻ったときに自動で入れる要求は書かない（キーボードの確かめる画面から入れる）
        ResultEditView(model: model, sessionID: target.sessionID, insertsOnReturn: false) { _ in
          false
        }
      }
    }
  }

  /// 済んでいない準備の手順。飛ばした・要らない手順は含めない
  private var remainingSetupSteps: [SetupStep]? {
    let checklist = setup.checklist(
      hasSpeechModel: speechModel != nil, speechModel: speechModel?.availability)
    return SetupStep.allCases.filter { !checklist.state(of: $0).isSettled }
  }

  /// 準備が残っているときのカード（×で閉じられる。やり直しは設定の「準備をやり直す」）
  private func setupCard(_ remaining: [SetupStep]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text("準備があと \(remaining.count) つ")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Color.utterText)
          Text(remaining.map(\.title).joined(separator: "・"))
            .font(.system(size: 13))
            .foregroundStyle(Color.utterSecondary)
        }
        Spacer()
        Button {
          setupCardDismissed = true
        } label: {
          Image(systemName: "xmark")
            .foregroundStyle(Color.utterSecondary)
        }
        .accessibilityLabel("準備のカードを閉じる")
      }
      Button("続ける", action: openSetup)
        .buttonStyle(UtterOutlineButtonStyle())
    }
    .utterCard()
  }

  /// 直前の録音の知らせ（整形できなかった理由・保存できなかった文章のコピー・失敗）
  @ViewBuilder private var noticesCard: some View {
    if model.stopNotice != nil || model.refinementNotice != nil || model.failure != nil
      || model.unsavedText != nil
    {
      VStack(alignment: .leading, spacing: 8) {
        if let stopNotice = model.stopNotice {
          Text(stopNotice.message)
        }
        if let refinementNotice = model.refinementNotice {
          Text(refinementNotice.message)
        }
        if let failure = model.failure {
          Text(failure.message)
            .foregroundStyle(Color.utterWarningText)
        }
        if model.unsavedText != nil {
          Text("入れられなかった文章をこの端末に残しています。コピーして使えます。")
          Button("コピー") { Task { await model.copyUnsavedText() } }
            .buttonStyle(UtterOutlineButtonStyle())
        }
        if model.failure != nil {
          Button("閉じる") { model.dismissError() }
            .buttonStyle(UtterOutlineButtonStyle())
        }
      }
      .font(.system(size: 15))
      .foregroundStyle(Color.utterText)
      .utterCard()
    }
  }

  /// まだ入れていない文章（コピー・直す・消す）
  private var unsentSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      UtterSectionLabel("まだ入れていない文章")
      if let copyNotice = model.copyNotice {
        Text(copyNotice.message).font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      if let discardNotice = model.discardNotice {
        Text(discardNotice.message).font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      if model.isRescueListUnavailable {
        Text("保存した結果を読み込めませんでした。端末のロック中なら、解除してから引き下げて読み直してください。")
          .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      if model.rescueList.unavailableCount > 0 {
        Text("端末のロック中のため読めない結果が \(model.rescueList.unavailableCount) 件あります。")
          .font(.system(size: 13)).foregroundStyle(Color.utterSecondary)
      }
      let items = model.rescueList.items.filter { $0.state.text != nil }
      if items.isEmpty {
        Text("まだ入れていない文章はありません。")
          .font(.system(size: 15))
          .foregroundStyle(Color.utterSecondary)
          .utterCard()
      }
      ForEach(items, id: \.sessionID) { item in
        UnsentRow(
          item: item,
          copy: { Task { await model.copyResult(item.sessionID) } },
          edit: { editing = EditingTarget(sessionID: item.sessionID) },
          discard: { Task { await model.discardResult(item.sessionID) } })
      }
    }
  }

  /// ホームで警告する個人署名の残り。期限が近い・過ぎたときだけ（12.6節）
  private var signingWarning: SigningExpiryStatus? {
    guard let status = signingExpiry?.status(at: Date()), status.isWarning else { return nil }
    return status
  }
}

/// まだ入れていない文章の1件。本文はコピーしてよい状態のときだけ出す（iOS-07, iOS-IPC-05）
private struct UnsentRow: View {
  let item: SharedResultRescueItem
  let copy: () -> Void
  let edit: () -> Void
  let discard: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let text = item.state.text {
        Text(text)
          .font(.system(size: 15))
          .lineSpacing(5)
          .foregroundStyle(Color.utterText)
          .textSelection(.enabled)
      }
      HStack {
        Text(item.createdAt, style: .relative)
          .font(.system(size: 13))
          .foregroundStyle(Color.utterSecondary)
        if let label = item.state.warning {
          Text(label)
            .font(.system(size: 13))
            .foregroundStyle(Color.utterWarningText)
        }
      }
      // 期限を設けない結果は残り時間を出さない
      TimelineView(.periodic(from: .now, by: 15)) { timeline in
        if let remaining = ResultRemainingTime.message(until: item.expiresAt, at: timeline.date) {
          Text(remaining)
            .font(.system(size: 13))
            .foregroundStyle(Color.utterWarningText)
        }
      }
      HStack(spacing: 8) {
        Button("コピー", action: copy)
          .buttonStyle(UtterOutlineButtonStyle())
        Button("直す", action: edit)
          .buttonStyle(UtterOutlineButtonStyle())
        Button("消す", role: .destructive, action: discard)
          .buttonStyle(UtterOutlineButtonStyle(role: .destructive))
          .accessibilityLabel("この文章を消す")
      }
    }
    .utterCard(padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
  }
}

/// ホームの履歴（iOS-HIST-03, #298）。履歴をオンにしているときだけ、日付ごとに新しい順で出す。端末の外には出さない。
/// 入力履歴の画面のモデルは共有せず（開閉で互いの一覧を消し合うため）、直近の件を読むだけにする
struct HomeHistorySection: View {
  let history: MainAppInputHistory
  /// 読み直しのきっかけ（引き下げ・前面に戻ったとき）
  let reloadToken: Int
  @State private var entries: [InputHistoryEntry] = []
  /// 読み込めなかった（空の一覧とは区別し、読み直しを促す）
  @State private var loadFailed = false

  /// ホームに出す件数の上限。続きは入力履歴の画面で見る
  static let maximumCount = 30

  var body: some View {
    Group {
      if loadFailed {
        Text("履歴を読み込めませんでした。下に引いて読み直してください。")
          .font(.system(size: 13))
          .foregroundStyle(Color.utterSecondary)
      } else if !entries.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(Self.grouped(entries), id: \.id) { group in
            UtterSectionLabel(group.title)
            VStack(alignment: .leading, spacing: 0) {
              ForEach(Array(group.entries.enumerated()), id: \.element.sessionID) {
                index, entry in
                if index > 0 { Divider().overlay(Color.utterLine) }
                VStack(alignment: .leading, spacing: 4) {
                  Text(entry.text)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.utterText)
                    .textSelection(.enabled)
                  Text(entry.createdAt, style: .time)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.utterSecondary)
                }
                .padding(.vertical, 10)
              }
            }
            .utterCard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
          }
          NavigationLink("入力履歴をすべて見る") {
            InputHistoryView(history: history)
          }
          .font(.system(size: 15))
        }
      }
    }
    .task(id: reloadToken) {
      let result = await history.recentEntries(limit: Self.maximumCount)
      // 取り消された読み込み（表示を離れた・新しい読み込みが始まった）の結果で、一覧を書き戻さない
      guard !Task.isCancelled else { return }
      switch result {
      case .disabled:
        entries = []
        loadFailed = false
      case .loaded(let loaded):
        entries = loaded
        loadFailed = false
      case .failed:
        entries = []
        loadFailed = true
      }
    }
    .onDisappear {
      // 表示していない間は本文を持たない
      entries = []
    }
  }

  /// 日付ごとにまとめる（今日・昨日・それより前は日付）
  static func grouped(
    _ entries: [InputHistoryEntry]
  ) -> [(id: DateComponents, title: String, entries: [InputHistoryEntry])] {
    let calendar = Calendar.current
    var groups: [(id: DateComponents, title: String, entries: [InputHistoryEntry])] = []
    for entry in entries {
      let title: String
      if calendar.isDateInToday(entry.createdAt) {
        title = "今日"
      } else if calendar.isDateInYesterday(entry.createdAt) {
        title = "昨日"
      } else {
        title = entry.createdAt.formatted(.dateTime.month().day().weekday())
      }
      // 年をまたいでも同じ日付の見出しを1つにまとめない（ID は年月日）
      let id = calendar.dateComponents([.year, .month, .day], from: entry.createdAt)
      if groups.last?.id == id {
        groups[groups.count - 1].entries.append(entry)
      } else {
        groups.append((id, title, [entry]))
      }
    }
    return groups
  }
}

extension SharedResultRescueState {
  /// 注意を添える状態（挿入されたか不明など）。挿入を待っているだけなら `nil`
  fileprivate var warning: String? {
    switch self {
    case .insertionUnknown: "入ったか不明（入力欄を確かめてください）"
    // 本文を出す（挿入を待っている・入ったか不明の）結果だけを並べるため、ほかの状態は出さない
    case .notInserted, .inserting, .inserted, .expired, .invalidTimestamp: nil
    }
  }

  fileprivate var text: String? {
    switch self {
    case .notInserted(let text), .insertionUnknown(let text): text
    case .inserting, .inserted, .expired, .invalidTimestamp: nil
    }
  }
}
