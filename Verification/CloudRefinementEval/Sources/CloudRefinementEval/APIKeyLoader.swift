import Foundation
import Security
import UtterAI

/// API キーを環境変数かログインキーチェーンから読む（AC-12）。
///
/// キーの値はリポジトリ・ログ・出力・エラーに出さない。読むのは `--yes` で送るときだけ（dry-run では読まない）。
/// アプリの Keychain の項目（data protection keychain、アプリの署名に紐づく）はこの道具からは読めないため、
/// キーチェーンから読む場合は、利用者がログインキーチェーンに汎用パスワードとして登録したものを読む（README）。
public enum APIKeyLoader {
  /// ログインキーチェーンの読み出し。`service`・`account` の汎用パスワードの値を返す。なければ `nil`
  public typealias KeychainLookup =
    @Sendable (_ service: String, _ account: String) throws(APIKeyLoadError) -> String?

  public static func load(
    from source: EvalOptions.APIKeySource,
    environment: [String: String],
    keychain: KeychainLookup = loginKeychainPassword
  ) throws(APIKeyLoadError) -> APIKey {
    let raw: String?
    switch source {
    case .environment(let name):
      raw = environment[name]
    case .keychain(let service, let account):
      raw = try keychain(service, account)
    }
    guard let raw else { throw .notFound }
    do {
      return try APIKey(raw)
    } catch {
      throw .invalid
    }
  }

  /// ログインキーチェーン（data protection keychain ではない）の汎用パスワードを読む。
  /// 初回はアクセスの許可を macOS が確かめる
  public static func loginKeychainPassword(service: String, account: String)
    throws(APIKeyLoadError) -> String?
  {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess else { throw .keychainFailed(code: status) }
    guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
      throw .invalid
    }
    return string
  }
}

/// API キーを読めない理由。キーの値は持たない
public enum APIKeyLoadError: Error, Hashable, Sendable {
  case notFound
  /// API キーとして使えない値（空・使えない文字を含む）
  case invalid
  case keychainFailed(code: Int32)

  public func message(for source: EvalOptions.APIKeySource) -> String {
    let place =
      switch source {
      case .environment(let name): "環境変数 \(name)"
      case .keychain(let service, let account):
        "ログインキーチェーン（サービス \(service)、アカウント \(account)）"
      }
    return switch self {
    case .notFound: "\(place) に API キーがありません"
    case .invalid: "\(place) の値を API キーとして使えません"
    case .keychainFailed(let code): "\(place) を読めません（OSStatus \(code)）"
    }
  }
}
