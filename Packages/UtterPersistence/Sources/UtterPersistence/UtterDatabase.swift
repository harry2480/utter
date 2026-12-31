import Foundation
import GRDB

/// 辞書・使用量・任意の入力履歴・使用量と費用の統計・任意の質問の履歴・翻訳の履歴・ペットの育成の記録を保存する SQLite データベース（3章, TXT-03, AI-05, AI-08, 7章, ASK-08, TRN-12, PET-05）。
///
/// 開くたびにスキーマ移行（マイグレーション）を適用する。テストは `inMemory()` を使う。
/// iOS の入力履歴（iOS-HIST-05）は、同じスキーマを別のファイルとして開き、`inputHistory` 表だけを使う。
/// 読み書きは同期的にディスクへアクセスするため、メインスレッド以外から呼ぶ。
public struct UtterDatabase: Sendable {
  let writer: any DatabaseWriter

  /// `url` のファイルを開く（なければ作る）
  public static func open(at url: URL) throws -> UtterDatabase {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // 同じファイルを別のインスタンスやプロセスが開いていても、書き込みのロックをしばらく待つ
    var configuration = Self.configuration
    configuration.busyMode = .timeout(5)
    return try UtterDatabase(writer: DatabaseQueue(path: url.path, configuration: configuration))
  }

  /// メモリ上のデータベースを開く。閉じると内容は消える
  public static func inMemory() throws -> UtterDatabase {
    try UtterDatabase(writer: DatabaseQueue(configuration: configuration))
  }

  /// 削除した行（入力履歴の本文など）がファイルの空き領域に残らないよう、削除した領域を上書きする（7章）
  private static var configuration: Configuration {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      try db.execute(sql: "PRAGMA secure_delete = ON")
    }
    return configuration
  }

  private init(writer: any DatabaseWriter) throws {
    try Self.migrator.migrate(writer)
    self.writer = writer
  }

  /// 版ごとのスキーマ移行。登録済みの移行は変更せず、新しい版を追加する
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.create(table: "dictionaryTerm") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("spelling", .text).notNull().unique()
      }
      try db.create(table: "replacementRule") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("pattern", .text).notNull().unique()
        table.column("replacement", .text).notNull()
        table.column("ignoresCase", .boolean).notNull()
      }
      // 金額は Decimal の誤差を避けるため文字列で持つ
      try db.create(table: "monthlyUsage") { table in
        table.column("monthIndex", .integer).notNull()
        table.column("currencyCode", .text).notNull()
        table.column("amount", .text).notNull()
        table.primaryKey(["monthIndex", "currencyCode"])
      }
    }
    // 入力履歴（7章, AC-12）。初期無効で、有効にした利用者だけが使う
    migrator.registerMigration("v2") { db in
      try db.create(table: "inputHistory") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("sessionID", .text).notNull().unique()
        table.column("text", .text).notNull()
        table.column("createdAt", .double).notNull().indexed()
      }
    }
    // 使用量と費用の統計（AI-08）。本文・音声・入力先を持たない数だけを残す。
    // 予算の判定に使う月の合計（monthlyUsage）とは別の表にし、統計を消しても予算の判定を変えない
    migrator.registerMigration("v3") { db in
      try db.create(table: "usageEvent") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("occurredAt", .double).notNull()
        // 記録した時点の端末の暦で区切った月（UsageMonth の通し番号）と日（YYYYMMDD）
        table.column("monthIndex", .integer).notNull().indexed()
        table.column("dayIndex", .integer).notNull()
        table.column("purpose", .text).notNull()
        table.column("destination", .text)
        table.column("model", .text)
        table.column("inputTokens", .integer)
        table.column("outputTokens", .integer)
        table.column("audioSeconds", .double)
        // 金額は Decimal の誤差を避けるため文字列で持つ（monthlyUsage と同じ）
        table.column("costAmount", .text)
        table.column("currencyCode", .text)
        table.column("priceTableUpdatedOn", .integer)
        table.column("outcome", .text).notNull()
        table.column("failure", .text)
        table.column("recordingSeconds", .double)
        table.column("characterCount", .integer)
      }
    }
    // iOS の入力履歴（iOS-HIST-02）。整形前の文（認識したままの文）と整形の結果の区分を足す。
    // どちらも NULL 可で、macOS の既存の行と macOS が書く行は NULL のまま（今までどおり読める）
    migrator.registerMigration("v4") { db in
      try db.alter(table: "inputHistory") { table in
        table.add(column: "rawText", .text)
        table.add(column: "refinementOutcome", .text)
      }
    }
    // 辞書語の読み（iOS-IME-05, iAC-16）。NULL 可で、既存の語と macOS が書く語は読みなし（今までどおり読める）
    migrator.registerMigration("v5") { db in
      try db.alter(table: "dictionaryTerm") { table in
        table.add(column: "reading", .text)
      }
    }
    // 「気軽に聞く」の質問の履歴（ASK-08, #445）。既定で残さず、有効にした利用者だけが使う。
    // 1つの会話を1行にし、やり取りは JSON で持つ。探すのは質問と回答だけ（searchText。添えた文は含めない）
    migrator.registerMigration("v6") { db in
      try db.create(table: "askHistory") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("conversationID", .text).notNull().unique()
        table.column("startedAt", .double).notNull()
        table.column("updatedAt", .double).notNull().indexed()
        table.column("turns", .text).notNull()
        table.column("searchText", .text).notNull()
      }
    }
    // 翻訳の履歴（TRN-12）。この Mac の中だけに保存し、設定でオフにできる。1回の翻訳を1行にし、訳案は JSON で持つ
    migrator.registerMigration("v7") { db in
      try db.create(table: "translationHistory") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("entryID", .text).notNull().unique()
        table.column("createdAt", .double).notNull()
        table.column("updatedAt", .double).notNull().indexed()
        table.column("source", .text).notNull()
        table.column("sourceLanguage", .text)
        table.column("target", .text).notNull()
        table.column("candidates", .text).notNull()
        table.column("note", .text)
      }
    }
    // 翻訳の履歴にキーフレーズ（TRN-15）を足す。JSON で持ち、NULL 可（v7 の行とキーフレーズのない翻訳は NULL のまま読める）
    migrator.registerMigration("v8") { db in
      try db.alter(table: "translationHistory") { table in
        table.add(column: "keyPhrases", .text)
      }
    }
    // 翻訳の履歴に続きの質問と回答（TRN-17）を足す。JSON で持ち、NULL 可（v8 までの行と質問のない翻訳は NULL のまま読める）
    migrator.registerMigration("v9") { db in
      try db.alter(table: "translationHistory") { table in
        table.add(column: "followUps", .text)
      }
    }
    // ペットの育成の記録（PET-05, PET-06）。数だけを残し、本文・入力先・時刻を持たない。使用量の統計（usageEvent）とは別に持つ
    migrator.registerMigration("v10") { db in
      try db.create(table: "petGrowth") { table in
        table.column("petID", .text).primaryKey()
        table.column("level", .integer).notNull()
        table.column("experience", .integer).notNull()
        table.column("bond", .integer).notNull()
        table.column("stage", .integer).notNull()
        table.column("finalForm", .text)
        // 前の段階の見た目に戻しているときの段階。NULL なら今の段階の見た目
        table.column("shownStage", .integer)
        // 最終進化の姿を決める累計
        table.column("characterCount", .integer).notNull()
        table.column("inputCount", .integer).notNull()
      }
      // 利用者のポイント。1行だけ（id = 1）
      try db.create(table: "petWallet") { table in
        table.column("id", .integer).primaryKey().check { $0 == 1 }
        table.column("points", .integer).notNull()
      }
      // 日ごとの量。日は記録した時点の端末の暦で区切る（YYYYMMDD）
      try db.create(table: "petDay") { table in
        table.column("dayIndex", .integer).primaryKey()
        table.column("characterCount", .integer).notNull()
        table.column("inputCount", .integer).notNull()
      }
    }
    // 温めているたまご（PET-07）。種類と、手に入れてからの音声入力の回数だけを持つ
    migrator.registerMigration("v11") { db in
      try db.create(table: "petEgg") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("kind", .text).notNull()
        table.column("inputCount", .integer).notNull()
      }
    }
    // ペットの着せ替え（PET-08）。ポイントと交換したアイテムと、ペットごとに付けているアイテムだけを持つ
    migrator.registerMigration("v12") { db in
      try db.create(table: "petItem") { table in
        table.column("itemID", .text).primaryKey()
      }
      try db.create(table: "petOutfit") { table in
        table.column("petID", .text).notNull()
        table.column("slot", .text).notNull()
        table.column("itemID", .text).notNull()
        table.primaryKey(["petID", "slot"])
      }
    }
    // ミッションと実績の報酬を受け取った印（PET-09）。period は実績が 0、ミッションが日か週の月曜（YYYYMMDD）
    migrator.registerMigration("v13") { db in
      try db.create(table: "petClaim") { table in
        table.column("goalID", .text).notNull()
        table.column("period", .integer).notNull()
        table.primaryKey(["goalID", "period"])
      }
    }
    // ペットの部屋の、ポイントと交換した家具（PET-10）
    migrator.registerMigration("v14") { db in
      try db.create(table: "petFurniture") { table in
        table.column("furnitureID", .text).primaryKey()
      }
    }
    // 部屋の家具の置き方（壁紙と床も1行ずつ）と、部屋に入れたペット（PET-10）
    migrator.registerMigration("v15") { db in
      try db.create(table: "petRoomItem") { table in
        table.column("furnitureID", .text).primaryKey()
        table.column("x", .integer).notNull()
        table.column("y", .integer).notNull()
        table.column("layer", .integer).notNull()
      }
      try db.create(table: "petRoomPet") { table in
        table.column("petID", .text).primaryKey()
      }
    }
    // 日記に載せる育成のできごと（PET-11）。subject はペット・実績・アイテム・家具の識別子（ポイントだけの報酬なら空）
    migrator.registerMigration("v16") { db in
      try db.create(table: "petEvent") { table in
        table.autoIncrementedPrimaryKey("id")
        table.column("dayIndex", .integer).notNull().indexed()
        table.column("kind", .text).notNull()
        table.column("subject", .text).notNull()
        table.column("value", .integer)
      }
    }
    // 単価がないモデルへの送信に 0 円と記録していた統計（AI-05, AI-08）を、費用なし（単価なし）に直す。金額は計算し直さない。
    // トークン数が 0 と分かっている記録は、単価があっても 0 円のため変えない
    migrator.registerMigration("v17") { db in
      try db.execute(
        sql: """
          UPDATE usageEvent SET costAmount = NULL, currencyCode = NULL, priceTableUpdatedOn = NULL
          WHERE costAmount = '0' AND NOT (inputTokens IS 0 AND outputTokens IS 0)
          """)
    }
    return migrator
  }
}
