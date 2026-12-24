import SwiftUI
import UtterCore

/// 送るのに足りないものと、「AIと料金」を開くボタン（AC-06）。そろっていれば、そのことを示す。
/// 状態は設定画面がタブを開くたびに読む（`SettingsView`）
struct CloudReadinessRow: View {
  let models: SettingsModels
  let use: CloudUse
  /// 足りない間にどうなるか
  var fallback = ""
  /// そろっているときに、そのことを示すか
  var showsReady = true

  var body: some View {
    Group {
      if let missing = models.readiness.missing(for: use) {
        if missing.isEmpty {
          if showsReady {
            UtterSettingRow(title: "必要なものはそろっています") {
              Image(systemName: "checkmark.circle")
                .foregroundStyle(UtterTheme.windowSecondaryText)
                .accessibilityHidden(true)
            }
          }
        } else {
          UtterSettingRow(
            title: "まだ使えません", detail: "足りないもの：\(missing.joined(separator: "・"))。\(fallback)"
          ) {
            Button("「AIと料金」で用意する") { models.navigation.show(.ai) }
          }
        }
      }
    }
  }
}

/// 送信の許可のスイッチ（AC-06）。同意の画面と同じ状態を変え、送る内容・送信先・送らないものを同じ説明から出す
struct ConsentToggleSection: View {
  let title: String
  let model: ConsentSettingsModel
  let rows: [(title: String, transmission: CloudTransmission)]

  var body: some View {
    SettingsCardSection(title: title, footer: "オフにすると、次から送りません。") {
      ForEach(rows.indices, id: \.self) { index in
        let row = rows[index]
        let disclosure = ConsentDisclosure(scope: .transmission(row.transmission))
        if index > 0 { UtterCardDivider() }
        UtterToggleRow(
          title: row.title,
          detail:
            "送信先：\(disclosure.destination)\n送るもの：\(disclosure.content)。\n送らないもの：\(disclosure.notSent.joined(separator: "、"))。\n"
            + (disclosure.note ?? ""),
          isOn: Binding(
            get: { model.screen.consent.allows(row.transmission) },
            set: { model.setGranted($0, for: .transmission(row.transmission)) }))
      }
      if model.saveFailed {
        SettingsErrorText("送信の許可を保存できませんでした。もう一度操作してください。")
      }
    }
  }

}
