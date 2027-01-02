import SwiftUI
import UtterPersistence
import UtteriOSKit

/// 待機セッションの開始・終了と設定（iOS-04・iOS-05）。
///
/// 待機を始めると、キーボードのマイクの操作で本体アプリへ移らずに録音できる。待機中もマイクは合図まで
/// ミュートされ、無操作が続くと自動で終わる。
struct StandbySection: View {
  /// 出す部分（#298）。ホームは待機の状態、設定の「キーボード」は設定の行
  enum Part {
    case status
    case settings
  }

  let driver: StandbyDriver
  /// 本体アプリで録音中（または認識中）か。待機は録音が済んでから始める
  let isRecording: Bool
  let part: Part
  @State private var insertionMode: StandbyInsertionMode
  @State private var idleTimeoutMinutes: Int
  @State private var keepsRecording: Bool
  /// 「使い方」を開いているか
  @State private var showsSteps = false
  /// 録音中に待機をやめるときの確認を出しているか
  @State private var confirmsEnd = false
  private let preferences = StandbyPreferences()
  /// 閉じた後も続く録音の上限（分）。録音の上限の既定から求める
  private static let maxCaptureMinutes = Int(
    StandbySessionConfiguration.defaultMaxCaptureDuration.components.seconds / 60)

  init(driver: StandbyDriver, isRecording: Bool, part: Part) {
    self.driver = driver
    self.isRecording = isRecording
    self.part = part
    let preferences = StandbyPreferences()
    _insertionMode = State(initialValue: preferences.insertionMode)
    _idleTimeoutMinutes = State(initialValue: preferences.idleTimeoutMinutes)
    _keepsRecording = State(initialValue: preferences.keepsRecordingWhenKeyboardCloses)
  }

  var body: some View {
    Group {
      switch part {
      case .status: statusCard
      case .settings: settingsCard
      }
    }
    // ホームと設定は別のタブで、UserDefaults の変更は SwiftUI が見ていないため、表示されるたびに読み直す
    // （設定のタブで変えた値をホームの説明に出す）
    .onAppear(perform: reloadPreferences)
  }

  /// 保存した値を読み直す。値が変わらなければ書き戻さない
  private func reloadPreferences() {
    let preferences = StandbyPreferences()
    if insertionMode != preferences.insertionMode { insertionMode = preferences.insertionMode }
    if idleTimeoutMinutes != preferences.idleTimeoutMinutes {
      idleTimeoutMinutes = preferences.idleTimeoutMinutes
    }
    if keepsRecording != preferences.keepsRecordingWhenKeyboardCloses {
      keepsRecording = preferences.keepsRecordingWhenKeyboardCloses
    }
  }

  /// 待機の状態と、始める・やめるトグル（#298 の後、ホームの場所を取らないよう1行にした）。
  ///
  /// トグルは実際の待機の状態を映す（始めるのに時間がかかる・失敗することがあるため、押した側の値を持たない）。
  /// 下の1行に今の状態か知らせを出し、使い方の手順は折りたたんで残す
  private var statusCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        UtterStatusDot(color: driver.isStandingBy ? .utterAccent : .utterIdleDot)
        Toggle(isOn: standbyBinding) {
          Text("待機")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.utterText)
        }
        .tint(Color.utterAccent)
        .disabled(driver.isStarting || (!driver.isStandingBy && isRecording))
        // 1回のフォーカスで、オン・オフに加えて下の1行の状態も読み上げる
        .accessibilityHint(summary.text)
      }
      Text(summary.text)
        .font(.system(size: 13))
        .lineSpacing(3)
        .foregroundStyle(Color.utterSecondary)
        .fixedSize(horizontal: false, vertical: true)
      DisclosureGroup(isExpanded: $showsSteps) {
        steps.padding(.top, 8)
      } label: {
        Text("使い方")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(Color.utterSecondary)
      }
      .tint(Color.utterSecondary)
    }
    .utterCard(padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    .confirmationDialog(
      "録音を捨てて待機をやめますか？", isPresented: $confirmsEnd, titleVisibility: .visible
    ) {
      Button("録音を捨てて待機をやめる", role: .destructive) {
        // 押した時点で待機が終わっていれば何もしない
        guard driver.isStandingBy else { return }
        Task.immediate { await driver.end() }
      }
      Button("続ける", role: .cancel) {}
    } message: {
      Text("いま録音中です。待機をやめると、この録音は入りません。")
    }
    // 確かめている間に録音が終わったら（上限・割り込み・キーボードを閉じた・処理に進んだ）、確認を閉じる。
    // 捨てる録音がもうないため、「録音中」と出し続けない。待機は続けたままにし、やめるならもう一度トグルを押す
    .onChange(of: summary.confirmsBeforeEnding) { _, confirms in
      if !confirms { confirmsEnd = false }
    }
  }

  /// トグルの値。オンにすると待機を始め、オフにすると待機をやめる。
  /// 録音中にオフにしたときは、録音を捨ててよいか確かめる（小さなトグルは誤って触りやすいため）。
  /// 認識・整形中は結果が共有結果に保存されるため、確かめずに終える。
  /// 同じ処理の中で始める途中（`isStarting`）にし、続けての操作でトグルが二重に効かないようにする
  private var standbyBinding: Binding<Bool> {
    Binding(
      get: { driver.isStandingBy || driver.isStarting },
      set: { isOn in
        if isOn {
          guard !driver.isStandingBy, !isRecording else { return }
          Task.immediate { await driver.start() }
        } else {
          guard driver.isStandingBy else { return }
          if summary.confirmsBeforeEnding {
            confirmsEnd = true
          } else {
            Task.immediate { await driver.end() }
          }
        }
      })
  }

  /// トグルの下の1行と、オフにしたとき確かめるか
  private var summary: StandbyStatusSummary {
    let coordinator = driver.coordinator
    return StandbyStatusSummary(
      isStandingBy: driver.isStandingBy, isStarting: driver.isStarting,
      startFailed: driver.startFailed, endedByAudioLoss: coordinator.endedByAudioLoss,
      isRecording: isRecording, hostPhase: coordinator.hostPhase, failure: coordinator.failure,
      isRecordingDetached: coordinator.isRecordingDetached,
      idleTimeoutMinutes: idleTimeoutMinutes, maxCaptureMinutes: Self.maxCaptureMinutes)
  }

  private var steps: some View {
    VStack(alignment: .leading, spacing: 10) {
      step(1, driver.isStandingBy ? "文章を入れたいアプリに戻る" : "上のトグルで待機を始め、文章を入れたいアプリに戻る")
      step(2, "utter キーボードの「話す」を押す")
      step(
        3,
        lastStep)
    }
  }

  private var lastStep: String {
    switch insertionMode {
    case .preview: "話し終えたら止める。確かめて「カーソルの位置に入れる」を押す"
    case .automatic: "話し終えたら止める。文章が自動で入る"
    case .streaming: "話すそばから文章が入る。話し終えたら止める"
    }
  }

  private func step(_ number: Int, _ text: String) -> some View {
    HStack(spacing: 12) {
      Text("\(number)")
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(Color.utterOnStrongFill)
        .frame(width: 26, height: 26)
        .background(Color.utterStrongFill, in: Circle())
        .accessibilityHidden(true)
      Text(text)
        .font(.system(size: 15))
        .foregroundStyle(Color.utterText)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(number). \(text)")
  }

  /// 停止後の挿入のしかたと、無操作で終えるまでの時間。
  /// 見出しは設定画面の「キーボード」のグループの見出しを使う（カードに重ねて出すと、端が欠けて二重に見える）
  private var settingsCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(spacing: 0) {
        HStack {
          Text("文章の入れ方").foregroundStyle(Color.utterText)
          Spacer()
          Picker("文章の入れ方", selection: $insertionMode) {
            Text("止めたら自動で入れる").tag(StandbyInsertionMode.automatic)
            Text("止めたら確かめて入れる").tag(StandbyInsertionMode.preview)
            Text("話しながら入れる").tag(StandbyInsertionMode.streaming)
          }
          .labelsHidden()
          .onChange(of: insertionMode) { _, mode in preferences.insertionMode = mode }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        Divider().overlay(Color.utterLine)
        HStack {
          Text("待機を終えるまで").foregroundStyle(Color.utterText)
          Spacer()
          Picker("無操作で終える", selection: $idleTimeoutMinutes) {
            ForEach(StandbyPreferences.idleTimeoutChoices, id: \.self) { minutes in
              Text("\(minutes) 分").tag(minutes)
            }
          }
          .labelsHidden()
          .disabled(driver.isStandingBy)
          .onChange(of: idleTimeoutMinutes) { _, minutes in
            preferences.idleTimeoutMinutes = minutes
          }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        Divider().overlay(Color.utterLine)
        // 待機の途中では状態機械の設定を変えないため、待機中は変えられない（無操作で終える時間と同じ）
        Toggle("閉じても録音を続ける", isOn: $keepsRecording)
          .foregroundStyle(Color.utterText)
          .tint(Color.utterAccent)
          .disabled(driver.isStandingBy)
          .onChange(of: keepsRecording) { _, keeps in
            preferences.keepsRecordingWhenKeyboardCloses = keeps
          }
          .frame(minHeight: 44)
          .padding(.horizontal, 16)
      }
      .font(.system(size: 15))
      .background(Color.utterCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      if insertionMode == .streaming {
        Text(
          "「話しながら入れる」では、話している途中の文字から入れ、後で変わった部分は直します。間を置くと確定し、その後は変わりません。Claude では文章を整えません。「えーと」などを除き、辞書の置き換えだけをして入れます（文体が「そのまま」のときは、認識した文のまま入れます）。途中でカーソルを動かすと止まり、残りは確かめてから入れます。"
        )
        .font(.system(size: 13))
        .lineSpacing(3)
        .foregroundStyle(Color.utterSecondary)
        .padding(.horizontal, 4)
      }
      Text("待機中もマイクは使わず（入力はミュート）、録音を始めたときだけ使います。")
        .font(.system(size: 13))
        .foregroundStyle(Color.utterSecondary)
        .padding(.horizontal, 4)
      Text(
        "「閉じても録音を続ける」をオンにすると、録音中にアプリを切り替えても、録音は最大\(Self.maxCaptureMinutes)分続きます。キーボードに戻ってマイクを押すと止まり、結果は確かめてから入れます。パスワード欄などへ移ったときも止まりません。画面をロックすると捨てます（パスコードを設定していない端末では、ロックしても止まりません）。"
      )
      .font(.system(size: 13))
      .lineSpacing(3)
      .foregroundStyle(Color.utterSecondary)
      .padding(.horizontal, 4)
    }
  }
}
