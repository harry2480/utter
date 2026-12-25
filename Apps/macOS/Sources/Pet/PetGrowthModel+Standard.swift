import Foundation
import UtterPersistence

extension PetGrowthModel {
  /// 本番の構成。アプリで1つだけ開くデータベースに残す
  static func standard(
    settingsStore: AppSettingsStore, database: AppDatabaseProvider, calendar: Calendar
  ) -> PetGrowthModel {
    PetGrowthModel(
      settings: { settingsStore.load() },
      openStore: { PetGrowthStore(database: try await database.database()) }, calendar: calendar)
  }
}
