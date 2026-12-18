import Foundation
import Observation
import Security

/// Storage for the app token. Abstracted so tests don't touch the real Keychain.
protocol AppTokenStoring {
    func token() throws -> String?
    func save(_ token: String) throws
    func delete() throws
}

/// The app token (header `X-App-Token`) lives in the Keychain, never in UserDefaults.
/// Synced through iCloud Keychain like the device key, so it survives reinstalling the app.
/// Never log it.
nonisolated struct AppTokenStore: AppTokenStoring {
    static let service = "Wortschatz.cloud"
    static let account = "appToken"

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
    }

    func token() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw DeviceKeyStoreError.keychain(status)
        }
        return token
    }

    /// Replaces any existing token.
    func save(_ token: String) throws {
        try delete()
        var addQuery = baseQuery
        addQuery[kSecAttrSynchronizable as String] = kCFBooleanTrue
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        addQuery[kSecValueData as String] = Data(token.utf8)
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else { throw DeviceKeyStoreError.keychain(status) }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DeviceKeyStoreError.keychain(status)
        }
    }
}

enum CloudSettingsError: LocalizedError {
    case invalidURL
    case invalidToken

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Ungültige Adresse. Sie muss mit https:// beginnen, z. B. https://beispiel.workers.dev"
        case .invalidToken: "Ungültiges App-Token. Es darf nicht leer sein und keine Leerzeichen enthalten."
        }
    }
}

/// Server address and app token for the cloud backup, entered by the user in „Einstellungen“.
/// Nothing is hard-coded: without both values the app works offline and never syncs.
/// The address is kept in UserDefaults, the token in the Keychain.
@MainActor
@Observable
final class CloudSettings {
    static let baseURLKey = "cloud.baseURL"
    static let shared = CloudSettings()

    /// Saved server address (normalized), or nil.
    private(set) var baseURL: URL?
    /// True when a token is stored. The token itself is only read when a request is built.
    private(set) var hasToken = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tokenStore: AppTokenStoring

    init(defaults: UserDefaults = .standard, tokenStore: AppTokenStoring = AppTokenStore()) {
        self.defaults = defaults
        self.tokenStore = tokenStore
        baseURL = defaults.string(forKey: Self.baseURLKey).flatMap(Self.normalizedURL)
        hasToken = ((try? tokenStore.token()) ?? nil) != nil
    }

    var isConfigured: Bool { baseURL != nil && hasToken }

    /// A client for the saved server, or nil when the address or token is missing.
    func makeClient(session: URLSession = .shared) -> SyncClient? {
        guard let baseURL, let token = (try? tokenStore.token()) ?? nil, !token.isEmpty else { return nil }
        return SyncClient(baseURL: baseURL, session: session, appToken: token)
    }

    func saveBaseURL(_ text: String) throws {
        guard let url = Self.normalizedURL(text) else { throw CloudSettingsError.invalidURL }
        defaults.set(url.absoluteString, forKey: Self.baseURLKey)
        baseURL = url
    }

    func saveToken(_ text: String) throws {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidToken(token) else { throw CloudSettingsError.invalidToken }
        try tokenStore.save(token)
        hasToken = true
    }

    /// Forgets address and token (the device key and local progress stay).
    func clear() throws {
        defaults.removeObject(forKey: Self.baseURLKey)
        baseURL = nil
        try tokenStore.delete()
        hasToken = false
    }

    // MARK: Validation (static for tests)

    /// "https://host[/path]" without a trailing slash, or nil. Only https; adds it when missing.
    nonisolated static func normalizedURL(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(" ") else { return nil }
        if !value.contains("://") { value = "https://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host, host.contains("."),
              components.query == nil, components.fragment == nil,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    /// Header-safe: visible ASCII only, no spaces.
    nonisolated static func isValidToken(_ token: String) -> Bool {
        !token.isEmpty && token.count <= 512 && token.allSatisfy { $0.isASCII && !$0.isWhitespace && ($0.asciiValue ?? 0) > 32 && ($0.asciiValue ?? 127) < 127 }
    }
}
