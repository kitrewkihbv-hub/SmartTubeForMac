import CryptoKit
import Foundation

// MARK: - SavedAccount

/// Represents a persisted YouTube/Google OAuth session so users can switch
/// between multiple accounts without signing out.
public struct SavedAccount: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var primaryName: String
    public var primaryAvatarURL: URL?
    public var activeName: String
    public var activeAvatarURL: URL?
    public var accessToken: String?
    public var refreshToken: String
    public var tokenExpiry: Date?
    public var sapisid: String?
    public var gaiaId: String?
    public var activePageId: String?
    public var channels: [YouTubeChannel]
    public var lastUsedAt: Date

    public init(
        id: String,
        primaryName: String,
        primaryAvatarURL: URL? = nil,
        activeName: String,
        activeAvatarURL: URL? = nil,
        accessToken: String? = nil,
        refreshToken: String,
        tokenExpiry: Date? = nil,
        sapisid: String? = nil,
        gaiaId: String? = nil,
        activePageId: String? = nil,
        channels: [YouTubeChannel] = [],
        lastUsedAt: Date = Date()
    ) {
        self.id = id
        self.primaryName = primaryName
        self.primaryAvatarURL = primaryAvatarURL
        self.activeName = activeName
        self.activeAvatarURL = activeAvatarURL
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenExpiry = tokenExpiry
        self.sapisid = sapisid
        self.gaiaId = gaiaId
        self.activePageId = activePageId
        self.channels = channels
        self.lastUsedAt = lastUsedAt
    }

    public var displayName: String {
        activeName.isEmpty ? primaryName : activeName
    }

    public var resolvedAvatarURL: URL? {
        activeAvatarURL ?? primaryAvatarURL
    }

    /// Computes a deterministic identifier for an account so repeated token refreshes
    /// update the same entry rather than creating duplicates.
    public static func makeIdentifier(gaiaId: String?, primaryName: String?, refreshToken: String) -> String {
        if let gaiaId, !gaiaId.isEmpty {
            return "gaia:\(gaiaId)"
        }
        let digest = SHA256.hash(data: Data(refreshToken.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        if let primaryName, !primaryName.isEmpty {
            return "acct:\(primaryName.lowercased()):\(hex.prefix(8))"
        }
        return "tok:\(hex)"
    }
}

// MARK: - SavedAccountStore

/// Keychain-backed storage for multiple signed-in YouTube accounts.
public enum SavedAccountStore {
    private static let defaultService = "com.smarttube.auth.vault"
    private static let accountsKey = "st_saved_accounts_v1"
    private static let activeIdKey = "st_active_account_id_v1"

    /// Loads all saved accounts from Keychain.
    public static func loadAccounts(service: String = defaultService) -> [SavedAccount] {
        guard let raw = kcGet(service: service, key: accountsKey),
            let decoded = try? JSONDecoder().decode([SavedAccount].self, from: raw)
        else { return [] }
        return decoded.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    /// Saves the full list of accounts to Keychain.
    public static func saveAccounts(_ accounts: [SavedAccount], service: String = defaultService) {
        guard let encoded = try? JSONEncoder().encode(accounts) else { return }
        kcSet(service: service, key: accountsKey, data: encoded)
    }

    /// Loads the currently active account ID from Keychain.
    public static func loadActiveAccountId(service: String = defaultService) -> String? {
        guard let raw = kcGet(service: service, key: activeIdKey) else { return nil }
        return String(data: raw, encoding: .utf8)
    }

    /// Persists the currently active account ID to Keychain.
    public static func saveActiveAccountId(_ id: String?, service: String = defaultService) {
        let data = id.flatMap { $0.data(using: .utf8) }
        kcSet(service: service, key: activeIdKey, data: data)
    }

    /// Clears all stored multi-account entries.
    public static func clearAll(service: String = defaultService) {
        kcDelete(service: service, key: accountsKey)
        kcDelete(service: service, key: activeIdKey)
    }

    // MARK: - Keychain Helpers

    private static func kcGet(service: String, key: String) -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return data
    }

    private static func kcSet(service: String, key: String, data: Data?) {
        kcDelete(service: service, key: key)
        guard let data else { return }
        let addQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private static func kcDelete(service: String, key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
