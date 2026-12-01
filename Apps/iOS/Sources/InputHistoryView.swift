import SwiftUI
import UtterCore
import UtterPersistence
import UtteriOSKit

/// iOS の本体アプリの入力履歴の画面（iOS-HIST-01・03, iAC-19）。状態と操作は `InputHistoryScreenModel` が持ち、
/// ここは表示だけを行う。
///
/// オン・オフ（既定オフ）・保存期間（7日・30日・90日・無期限、既定30日）・全削除と、新しい順の一覧・検索・コピー・個別の削除を出す。
/// 開くたびに設定と履歴を読み込み、閉じたら一覧の本文と検索語を手放す。状態はアプリ全体で1つを使い回す（`MainAppInputHistory`）。
struct InputHistoryView: View {
  let history: MainAppInputHistory
  @State private var model: InputHistoryScreenModel?
  @State private var openFailed = false

  var body: some View {
    Group {
      if let model {
        InputHistoryContent(model: model, offersKeyboardHistory: history.offersKeyboardHistory)
      } else if openFailed {
        ContentUnavailableView(
          "履歴を開けませんでした", systemImage: "exclamationmark.triangle",
          description: Text("戻って、もう一度開いてください。"))
      } else {
        ProgressView()
      }
    }
    .background(Color.utterBackground)
    .navigationTitle("入力履歴")
    .task {
      do {
        let model = try await history.screenModel()
        // データベースを開く間に画面を閉じたら、閉じた画面に本文を読み込まない
        guard !Task.isCancelled else { return }
        // 挿入を待っていた結果を片付け、受け付けた保存を書き終えてから読む
        await history.settle()
        await history.waitForWrites()
        // 待つ間に画面を閉じたら開かない（閉じたモデルは `open()` まで本文を読み込まない）
        guard !Task.isCancelled else { return }
        self.model = model
        await model.open()
      } catch {
        openFailed = true
      }
    }
    .onDisappear {
      model?.close()
      model = nil
      openFailed = false
    }
  }
}

/// オン・オフに応じた画面
private struct InputHistoryContent: View {
  let model: InputHistoryScreenModel
  /// キーボードと結果を共有しているビルド（App Group を設定した）か。「キーボードに履歴を出す」はそのときだけ出す
  let offersKeyboardHistory: Bool
  @State private var query = ""
  @State private var confirmsDisable = false
  @State private var confirmsRemoveAll = false
  @State private var copied = false
  /// コピーの知らせを出した回数。後のコピーの知らせを、前のコピーの時間切れで消さないために使う
  @State private var copyNoticeCount = 0

  var body: some View {
    List {
      settingsSection
      if let failure = model.failure {
        Section {
          Label(failure.message(phase: model.phase), systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
        }
      }
      if model.phase == .enabled {
        entriesSection
      }
    }
    .utterListStyle()
    .searchable(text: $query, prompt: "整形後・認識したままの文で探す")
    .onChange(of: query) { _, newValue in
      copied = false
      Task { await model.search(newValue) }
    }
    .refreshable { await model.load() }
    .confirmationDialog(
      "履歴をオフにしますか？", isPresented: $confirmsDisable, titleVisibility: .visible
    ) {
      Button("オフにして履歴を削除", role: .destructive) {
        Task { await model.disable() }
      }
    } message: {
      Text("保存済みの履歴はすべて削除され、元に戻せません。")
    }
    .confirmationDialog(
      "履歴をすべて削除しますか？", isPresented: $confirmsRemoveAll, titleVisibility: .visible
    ) {
      Button("すべて削除", role: .destructive) {
        Task { await model.removeAll() }
      }
    } message: {
      Text("削除した履歴は元に戻せません。履歴はオンのままです。")
    }
  }

  /// オン・オフ・保存期間・全削除
  private var settingsSection: some View {
    Section {
      Toggle(
        "履歴を残す",
        isOn: Binding(
          get: { model.phase == .enabled },
          set: { enabled in
            if enabled {
              Task { await model.enable() }
            } else {
              confirmsDisable = true
            }
          })
      )
      .disabled(model.phase == .closed || model.isBusy)
      Picker(
        "保存期間",
        selection: Binding(
          get: { model.retention ?? .default },
          set: { retention in Task { await model.setRetention(retention) } })
      ) {
        ForEach(InputHistoryRetention.allCases, id: \.self) { retention in
          Text(retention.label).tag(retention)
        }
      }
      .disabled(model.retention == nil || model.isBusy)
      if offersKeyboardHistory {
        // 履歴がオンのときだけ選べる。履歴をオフにすると一緒にオフになる（iOS-HIST-04）
        Toggle(
          "キーボードに履歴を出す",
          isOn: Binding(
            get: { model.keyboardHistoryEnabled ?? false },
            set: { enabled in Task { await model.setKeyboardHistoryEnabled(enabled) } })
        )
        .disabled(model.phase != .enabled || model.keyboardHistoryEnabled == nil || model.isBusy)
      }
      Button("履歴をすべて削除…", role: .destructive) { confirmsRemoveAll = true }
        .disabled(model.phase != .enabled || model.isBusy)
    } footer: {
      Text(
        """
        オンにすると、このアプリで録音した結果とキーボードから録音した結果を、整形後の文・認識したままの文・日時とともに\
        この iPhone の中だけに残します。音声は残しません。端末のバックアップにも含めず、外部へ送信しません。
        「閉じても録音を続ける」で続けた録音は、キーボードから入れるか「入っていた」を選んだときだけ残します。
        保存期間を過ぎた履歴は自動で消します。オフにすると、残した履歴はすべて消します。
        """
          + (offersKeyboardHistory
            ? "\n「キーボードに履歴を出す」をオンにすると、整形後の文の最新20件だけを、キーボードと共有する場所に置きます"
              + "（認識したままの文と、整形できなかった履歴は置きません）。キーボードの「履歴」から選んで入れられます。" : "")
      )
    }
  }

  /// コピーして知らせる。VoiceOver で読み上げ、数秒で消す（次の操作でも消す）
  private func copy(_ text: String) async {
    await PasteboardCopier().copy(text)
    copied = true
    copyNoticeCount += 1
    let count = copyNoticeCount
    AccessibilityNotification.Announcement("コピーしました").post()
    try? await Task.sleep(for: .seconds(3))
    if count == copyNoticeCount { copied = false }
  }

  @ViewBuilder private var entriesSection: some View {
    Section {
      if copied {
        Text("コピーしました。")
          .foregroundStyle(Color.utterSecondary)
      }
      if model.entries.isEmpty {
        Text(model.query.isEmpty ? "履歴はありません。" : "見つかりませんでした。")
          .foregroundStyle(Color.utterSecondary)
      }
      ForEach(model.entries, id: \.sessionID) { entry in
        InputHistoryRow(entry: entry) { text in
          Task { await copy(text) }
        }
        .swipeActions {
          Button("削除", role: .destructive) {
            copied = false
            Task { await model.remove(session: entry.sessionID) }
          }
        }
      }
    }
  }
}

/// 履歴の1件。整形後の文と認識したままの文を、それぞれコピーできる
private struct InputHistoryRow: View {
  let entry: InputHistoryEntry
  let copy: (String) -> Void

  private var outcomeLabel: String {
    switch entry.refinementOutcome {
    case .notRefined: "整形できなかった"
    case .raw: "Raw（整形なし）"
    case .refined, nil: "整形した"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute())
        Spacer()
        Text(outcomeLabel)
      }
      .font(.system(size: 12))
      .foregroundStyle(Color.utterSecondary)
      Text(entry.text)
        .font(.system(size: 15))
        .foregroundStyle(Color.utterText)
        .lineLimit(6)
      if let raw = entry.rawText {
        Text("認識したまま: \(raw)")
          .font(.system(size: 13))
          .foregroundStyle(Color.utterSecondary)
          .lineLimit(4)
      }
      HStack {
        Button(entry.refinementOutcome == .refined ? "整形後をコピー" : "文をコピー") {
          copy(entry.text)
        }
        if let raw = entry.rawText {
          Button("認識したままをコピー") { copy(raw) }
        }
      }
      .buttonStyle(.bordered)
      .font(.system(size: 13))
    }
    .padding(.vertical, 4)
  }
}

extension InputHistoryRetention {
  /// 画面に出す名前
  fileprivate var label: String {
    switch self {
    case .sevenDays: "7日"
    case .thirtyDays: "30日"
    case .ninetyDays: "90日"
    case .unlimited: "無期限"
    }
  }
}

extension InputHistoryScreenFailure {
  /// 画面に出す文言。内部のエラーの詳細は出さない
  fileprivate func message(phase: InputHistoryScreenModel.Phase) -> String {
    switch self {
    case .settingsNotSaved:
      "設定を保存できませんでした。もう一度お試しください。"
    case .historyNotLoaded:
      "履歴を読み込めませんでした。端末のロック中なら、解除してから引き下げて読み直してください。"
    case .historyNotRemoved where phase == .disabled:
      // オフのまま開くと、残った履歴を削除し直す（InputHistoryScreenModel.load）
      "履歴を削除できませんでした。画面を開き直すと、もう一度削除します。"
    case .historyNotRemoved:
      "履歴を削除できませんでした。もう一度お試しください。"
    }
  }
}
