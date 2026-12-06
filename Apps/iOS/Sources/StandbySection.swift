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
  /// 録音中・処理中に待機をやめるときの確認を出しているか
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
      }
      Text(summary)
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
      Button("録音を捨てて待機をやめる", role: .destructive) { Task { await driver.end() } }
      Button("続ける", role: .cancel) {}
    } message: {
      Text("いま録音中か、文字にしている途中です。待機をやめると、この録音は入りません。")
    }
  }

  /// トグルの値。オンにすると待機を始め、オフにすると待機をやめる。
  /// 録音中・処理中にオフにしたときは、録音を捨ててよいか確かめる（小さなトグルは誤って触りやすいため）
  private var standbyBinding: Binding<Bool> {
    Binding(
      get: { driver.isStandingBy || driver.isStarting },
      set: { isOn in
        if isOn {
          guard !driver.isStandingBy, !isRecording else { return }
          Task { await driver.start() }
        } else {
          guard driver.isStandingBy else { return }
          switch driver.coordinator.hostPhase {
          case .recording, .processing: confirmsEnd = true
          default: Task { await driver.end() }
          }
        }
      })
  }

  /// トグルの下の1行。知らせ（失敗など）があればそれを、なければ今の状態を出す
  private var summary: String {
    if driver.startFailed { return "待機を始められませんでした。マイクを使えない状態です。" }
    let coordinator = driver.coordinator
    if !driver.isStandingBy {
      if coordinator.endedByAudioLoss, coordinator.hostPhase == .off {
        return "電話などの後にマイクを取り戻せなかったため、待機を終えました。"
      }
      if driver.isStarting { return "待機を始めています…" }
      if isRecording { return "このアプリで録音中は、待機を始められません。" }
      return "オンにすると、ほかのアプリでキーボードのマイクから話せます。何もしないまま \(idleTimeoutMinutes) 分で終わります。"
    }
    switch coordinator.hostPhase {
    case .failed:
      return coordinator.failure.map(Self.message) ?? "録音を捨てました。"
    case .off, .standby:
      return "マイクは止めています。キーボードのマイクを押すまで、音は拾いません。"
    default:
      return Self.busyDescription(coordinator.hostPhase, detached: coordinator.isRecordingDetached)
    }
  }

  private var steps: some View {
    VStack(alignment: .leading, spacing: 10) {
      step(1, driver.isStandingBy ? "文章を入れたいアプリに戻る" : "上のトグルで待機を始め、文章を入れたいアプリに戻る")
      step(2, "utter キーボードの「話す」を押す")
      step(
        3,
        insertionMode == .preview
          ? "話し終えたら止める。確かめて「カーソルの位置に入れる」を押す" : "話し終えたら止める。文章が自動で入る")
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

  /// 停止後の挿入のしかたと、無操作で終えるまでの時間
  private var settingsCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      UtterSectionLabel("キーボード")
      VStack(spacing: 0) {
        HStack {
          Text("止めたら").foregroundStyle(Color.utterText)
          Spacer()
          Picker("停止後の挿入", selection: $insertionMode) {
            Text("自動で入れる").tag(StandbyInsertionMode.automatic)
            Text("確かめて入れる").tag(StandbyInsertionMode.preview)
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

  /// 待機のほかのフェーズ（録音の途中・処理中・済んだあと）の説明
  private static func busyDescription(_ phase: StandbyHostState.Phase, detached: Bool) -> String {
    switch phase {
    case .recording where detached:
      "キーボードが閉じた後も録音を続けています。キーボードに戻ってマイクを押すと止まります。最大\(Self.maxCaptureMinutes)分で捨てます。"
    case .recording: "キーボードの操作で録音の途中です。終わると、また待機に戻ります。"
    case .processing: "認識と整形を行っています。終わると、また待機に戻ります。"
    case .done: "結果をキーボードへ渡しました。入力欄を確かめてください。"
    case .failed: "録音は入っていません。もう一度、キーボードのマイクで話せます。"
    case .off, .standby: "マイクは止めています。キーボードのマイクを押すまで、音は拾いません。"
    }
  }

  private static func message(for failure: StandbyFailure) -> String {
    switch failure {
    case .keyboardDismissed: "キーボードが閉じられたため、録音を捨てました。"
    case .keyboardHeartbeatLost: "キーボードの反応が途絶えたため、録音を捨てました。"
    case .captureLimitExceeded: "録音の上限を超えたため、録音を捨てました。"
    case .interrupted: "着信などで途切れたため、録音を捨てました。"
    case .supersededBySession: "別の録音が始まったため、前の録音を捨てました。"
    case .standbyEnded: "待機を終えたため、録音を捨てました。"
    case .deviceLocked: "画面がロックされたため、録音を捨てました。"
    case .noSpeech: "話した内容を認識できませんでした。"
    case .processingFailed: "文字にできませんでした。"
    case .refinementNotConfigured: "Claude の設定（同意・API キー・予算の単価表など）が足りないため、整形していません。"
    case .refinementFailed: "Claude で整形できなかったため、入力していません。"
    case .revisionFailed: "Claude で直せなかったため、直す前の文章のままにしました。"
    case .revisionTargetMissing: "直す文章が見つかりませんでした。"
    case .composeUnavailable: "Compose を使えない（同意・API キー）ため、録音しませんでした。"
    }
  }
}
