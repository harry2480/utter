import SwiftUI
import UtterCore
import UtterPersistence

/// 入力履歴のウインドウ（7章, AC-12）。状態と操作は `InputHistoryScreenModel` が持ち、ここは表示だけを行う。
///
/// 開くたびに設定と履歴を読み込み、閉じたら一覧の本文を手放す。状態はアプリ全体で1つを使い回す（`InputHistoryModelProvider`）。
struct InputHistoryWindow: View {
  let models: InputHistoryModelProvider
  @State private var model: InputHistoryScreenModel?
  @State private var openFailed = false

  var body: some View {
    Group {
      if let model {
        InputHistoryContent(model: model)
      } else if openFailed {
        ContentUnavailableView(
          "履歴を開けませんでした", systemImage: "exclamationmark.triangle",
          description: Text("ウインドウを閉じて、もう一度開いてください。"))
      } else {
        ProgressView()
      }
    }
    .frame(minWidth: 420, minHeight: 360)
    .task {
      do {
        let model = try await models.screenModel()
        // データベースを開く間にウインドウを閉じたら、閉じた画面に本文を読み込まない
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

/// 有効・無効に応じた画面
private struct InputHistoryContent: View {
  let model: InputHistoryScreenModel
  @State private var confirmsDisable = false
  @State private var confirmsRemoveAll = false
  @State private var query = ""
  /// 短くしてよいか確かめている保存期間。短くすると、過ぎた履歴がすぐ消えるため
  @State private var shorterRetention: InputHistoryRetention?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      switch model.phase {
      case .closed:
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      case .disabled:
        optIn.disabled(model.isBusy)
      case .enabled:
        header.disabled(model.isBusy)
        filters
        list.disabled(model.isBusy)
      }
      if let failure = model.failure {
        Label(failure.message(phase: model.phase), systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
      }
    }
    .padding()
    .onChange(of: query) { _, newValue in
      Task { await model.search(newValue) }
    }
    .confirmationDialog(
      "保存期間を短くしますか？",
      isPresented: Binding(
        get: { shorterRetention != nil }, set: { if !$0 { shorterRetention = nil } }),
      titleVisibility: .visible, presenting: shorterRetention
    ) { retention in
      Button("\(retention.label)にして古い履歴を削除", role: .destructive) {
        Task { await model.setRetention(retention) }
      }
    } message: { retention in
      Text("保存してから\(retention.label)を過ぎた履歴はすぐに削除され、元に戻せません。")
    }
    .confirmationDialog(
      "履歴を無効にしますか？", isPresented: $confirmsDisable, titleVisibility: .visible
    ) {
      Button("無効にして履歴を削除", role: .destructive) {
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
      Text("検索で出ていない履歴も含めて削除します。削除した履歴は元に戻せません。履歴の記録は有効のままです。")
    }
  }

  /// 無効のときの説明と、明示的に有効にする操作
  private var optIn: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("入力履歴は無効です").font(.title2)
      Text(
        """
        有効にすると、挿入した文章と日時をこの Mac の中だけに保存し、ここで見返し・コピー・削除できます。\
        履歴は外部へ送信しません。
        パスワード欄・機密アプリ・除外したアプリへの入力と、入力先を判定できないときは保存しません。
        無効に戻すと、保存済みの履歴はすべて削除します。
        """
      )
      .fixedSize(horizontal: false, vertical: true)
      Button("履歴を有効にする") {
        Task { await model.enable() }
      }
      Spacer()
    }
  }

  private var header: some View {
    HStack {
      Text("入力履歴は有効です").font(.headline)
      Spacer()
      Button("再読み込み") {
        Task { await model.load() }
      }
      Button("すべて削除…", role: .destructive) { confirmsRemoveAll = true }
        .disabled(model.entries.isEmpty && model.query.isEmpty)
      Button("履歴を無効にする…") { confirmsDisable = true }
    }
  }

  /// 保存期間の選択。長くするときはすぐ変え、短くするときは確かめてから変える
  private var retention: Binding<InputHistoryRetention> {
    Binding(
      get: { model.retention ?? .unlimited },
      set: { new in
        let current = model.retention ?? .unlimited
        guard new != current else { return }
        if (new.days ?? .max) < (current.days ?? .max) {
          shorterRetention = new
        } else {
          Task { await model.setRetention(new) }
        }
      })
  }

  /// 検索欄と保存期間。検索も操作として数えるため、入力の途中でフォーカスを失わないよう、検索欄は操作中も無効にしない
  private var filters: some View {
    HStack {
      TextField("履歴を検索", text: $query, prompt: Text("履歴を検索"))
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
      Picker("保存期間", selection: retention) {
        ForEach(InputHistoryRetention.allCases, id: \.self) { retention in
          Text(retention.label).tag(retention)
        }
      }
      .fixedSize()
      .disabled(model.isBusy)
    }
  }

  @ViewBuilder private var list: some View {
    if model.entries.isEmpty {
      if model.query.isEmpty {
        ContentUnavailableView("履歴はありません", systemImage: "clock")
      } else {
        ContentUnavailableView("見つかりませんでした", systemImage: "magnifyingglass")
      }
    } else {
      List(model.entries, id: \.sessionID) { entry in
        InputHistoryRow(entry: entry) {
          Task { await model.remove(session: entry.sessionID) }
        }
      }
    }
  }
}

/// 履歴の1件
private struct InputHistoryRow: View {
  let entry: InputHistoryEntry
  let remove: () -> Void

  var body: some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 4) {
        Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute())
          .font(.caption)
          .foregroundStyle(.secondary)
        Text(entry.text)
          .lineLimit(4)
      }
      Spacer()
      HistoryCopyButton(text: entry.text)
      Button("削除", role: .destructive, action: remove)
    }
    .padding(.vertical, 2)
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
      "履歴を読み込めませんでした。もう一度お試しください。"
    case .historyNotRemoved where phase == .disabled:
      // 無効のまま開くと、残った履歴を削除し直す（InputHistoryScreenModel.load）
      "履歴を削除できませんでした。ウインドウを開き直すと、もう一度削除します。"
    case .historyNotRemoved:
      "履歴を削除できませんでした。もう一度お試しください。"
    }
  }
}
