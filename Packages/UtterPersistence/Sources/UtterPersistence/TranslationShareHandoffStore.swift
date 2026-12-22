import Foundation

/// 共有から翻訳（iTRN-15）で受け渡すもの。文か、画像1枚（本体アプリが端末の中で文字を読み取る）
public enum TranslationShareHandoff: Hashable, Sendable {
  case text(String)
  case image(Data)
}

// 受け渡しの文・画像はログに出さない（文字列表現・リフレクションには種類と大きさだけを出す）
extension TranslationShareHandoff: CustomStringConvertible, CustomReflectable {
  public var description: String {
    switch self {
    case .text(let text): "TranslationShareHandoff.text(length: \(text.count))"
    case .image(let data): "TranslationShareHandoff.image(bytes: \(data.count))"
    }
  }

  public var customMirror: Mirror {
    Mirror(self, children: ["description": description])
  }
}

/// 共有から翻訳（iTRN-15）の受け渡し。共有拡張が受け取った文・画像を App Group に期限付きで置き、本体アプリが1回だけ読んだらすぐ消す。
///
/// - 文は 5,000 文字まで（TRN-09）、画像は 30MB まで（iTRN-11）。超えるものは置かない
/// - 期限（既定5分）を過ぎたものは読まずに消す。読むとき・置くときに、期限を過ぎたものをまとめて消す
/// - 受け渡しの文・画像はログ・エラーメッセージに出さない。ファイル名は受け渡しの ID だけで、本文を含めない
/// - 秘密情報・生音声は置かない（共有拡張は文と画像だけを受け取る）
public struct TranslationShareHandoffStore: Sendable {
  /// 置ける文字数の上限（TRN-09 の選択テキストと同じ）
  public static let maxCharacters = 5_000
  /// 置ける画像の大きさの上限（画像を翻訳 iTRN-11 と同じ）
  public static let maxImageBytes = 30 * 1024 * 1024
  /// 受け渡しの期限の既定
  public static let defaultLifetime: TimeInterval = 5 * 60

  /// 置けなかった理由
  public enum SaveError: Error, Equatable, Sendable {
    case empty
    case tooLong
    /// 画像が大きすぎる
    case imageTooLarge
    case unavailable
  }

  /// 受け渡しの見出し（`<ID>.json`）。画像は同じ ID の `<ID>.image` に置く
  private struct Payload: Codable {
    let text: String?
    let createdAt: Date
  }

  private static let payloadExtension = "json"
  private static let imageExtension = "image"

  private let directory: URL
  private let lifetime: TimeInterval

  /// - Parameters:
  ///   - directory: 受け渡しだけを置くディレクトリ（本番は App Group のコンテナの下）
  ///   - lifetime: 受け渡しの期限
  public init(directory: URL, lifetime: TimeInterval = Self.defaultLifetime) {
    self.directory = directory
    self.lifetime = lifetime
  }

  /// App Group のコンテナの下に置く。App Group を使えなければ `nil`（共有から翻訳を使わない, #56）
  public init?(groupIdentifier: String, lifetime: TimeInterval = Self.defaultLifetime) {
    let identifier = groupIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !identifier.isEmpty,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: identifier)
    else { return nil }
    self.init(
      directory: container.appending(path: "TranslationShare", directoryHint: .isDirectory),
      lifetime: lifetime)
  }

  /// 受け取った文を置き、受け渡しの ID を返す
  public func save(_ text: String, now: Date) throws(SaveError) -> UUID {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw .empty }
    guard trimmed.count <= Self.maxCharacters else { throw .tooLong }
    return try write(Payload(text: trimmed, createdAt: now), image: nil, now: now)
  }

  /// 受け取った画像を置き、受け渡しの ID を返す
  public func saveImage(_ data: Data, now: Date) throws(SaveError) -> UUID {
    guard !data.isEmpty else { throw .empty }
    guard data.count <= Self.maxImageBytes else { throw .imageTooLarge }
    return try write(Payload(text: nil, createdAt: now), image: data, now: now)
  }

  /// 受け渡しを1回だけ読み、すぐ消す。なければ・期限を過ぎていれば `nil`。
  /// 読めたら、ほかの受け渡し（前に置いて開かなかったもの）も消す（あとで今の作業を上書きしない）
  public func take(_ id: UUID, now: Date) -> TranslationShareHandoff? {
    withFileLock {
      removeExpiredFiles(now: now)
      return header(id, now: now).flatMap { consume(id, $0) }
    } ?? nil
  }

  /// 期限内の受け渡しのうち、いちばん新しいものを1回だけ読み、すぐ消す（URL で開けず、利用者が本体アプリを開いたとき）。
  /// ほかの受け渡しも消す
  public func takeLatest(now: Date) -> TranslationShareHandoff? {
    withFileLock {
      removeExpiredFiles(now: now)
      // 見出しだけで新しい順に並べ、使う1件の画像だけを読む（画像を何枚もメモリに載せない）
      let headers = ids().compactMap { id in header(id, now: now).map { (id: id, payload: $0) } }
        .sorted { $0.payload.createdAt > $1.payload.createdAt }
      for (id, payload) in headers {
        if let handoff = consume(id, payload) { return handoff }
      }
      return nil
    } ?? nil
  }

  /// 期限を過ぎた受け渡しを消す（見出しのない画像も消す）
  public func removeExpired(now: Date) {
    withFileLock { removeExpiredFiles(now: now) }
  }

  /// 共有拡張はメモリが限られるため、画像は読まない
  private func removeExpiredFiles(now: Date) {
    let alive = Set(ids().filter { header($0, now: now) != nil })
    for url in allFileURLs() {
      guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
        alive.contains(id)
      else {
        try? FileManager.default.removeItem(at: url)
        continue
      }
    }
  }

  /// 見出しを消せたときだけ中身を返す（2回読めるままにしない）。ほかの受け渡しも消す
  private func consume(_ id: UUID, _ payload: Payload) -> TranslationShareHandoff? {
    guard let handoff = content(id, payload),
      (try? FileManager.default.removeItem(at: payloadURL(id))) != nil
    else { return nil }
    for url in allFileURLs() { try? FileManager.default.removeItem(at: url) }
    return handoff
  }

  /// 共有拡張と本体アプリが同時に使っても、書きかけの画像を消したり、同じものを2回読んだりしないようにする。
  /// ロックを取れなければ `nil`
  private func withFileLock<T>(_ body: () -> T) -> T? {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      // 文・画像を端末のバックアップに含めない（この専用のディレクトリだけを除外する）
      var excluded = URLResourceValues()
      excluded.isExcludedFromBackup = true
      var directory = directory
      try directory.setResourceValues(excluded)
    } catch {
      return nil
    }
    let descriptor = open(directory.appending(path: ".lock").path, O_CREAT | O_RDWR, 0o600)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX) == 0 else { return nil }
    defer { flock(descriptor, LOCK_UN) }
    return body()
  }

  private func write(_ payload: Payload, image: Data?, now: Date) throws(SaveError) -> UUID {
    let id = UUID()
    let isSaved = withFileLock {
      removeExpiredFiles(now: now)
      let options: Data.WritingOptions = [
        .atomic, .completeFileProtectionUntilFirstUserAuthentication,
      ]
      do {
        // 画像を先に書き、見出しを後に書く（見出しがあれば画像もそろっている）
        if let image { try image.write(to: imageURL(id), options: options) }
        try JSONEncoder().encode(payload).write(to: payloadURL(id), options: options)
        return true
      } catch {
        try? FileManager.default.removeItem(at: imageURL(id))
        return false
      }
    }
    guard isSaved == true else { throw .unavailable }
    return id
  }

  /// 期限内の見出し。画像は読まない
  private func header(_ id: UUID, now: Date) -> Payload? {
    guard let data = try? Data(contentsOf: payloadURL(id)),
      let payload = try? JSONDecoder().decode(Payload.self, from: data)
    else { return nil }
    let age = now.timeIntervalSince(payload.createdAt)
    return age >= 0 && age <= lifetime ? payload : nil
  }

  /// 見出しの指す文か画像
  private func content(_ id: UUID, _ payload: Payload) -> TranslationShareHandoff? {
    if let text = payload.text { return .text(text) }
    guard let image = try? Data(contentsOf: imageURL(id)), !image.isEmpty else { return nil }
    return .image(image)
  }

  private func payloadURL(_ id: UUID) -> URL {
    directory.appending(path: "\(id.uuidString).\(Self.payloadExtension)")
  }

  private func imageURL(_ id: UUID) -> URL {
    directory.appending(path: "\(id.uuidString).\(Self.imageExtension)")
  }

  private func ids() -> [UUID] {
    allFileURLs().filter { $0.pathExtension == Self.payloadExtension }
      .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
  }

  private func allFileURLs() -> [URL] {
    // ロックのファイル（.lock）は除く
    (try? FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
  }
}
