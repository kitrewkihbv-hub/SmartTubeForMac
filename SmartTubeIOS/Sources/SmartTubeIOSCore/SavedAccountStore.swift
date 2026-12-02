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
    public static let defaultService = "com.smarttube.auth.vault"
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

    // MARK: - Keychain / macOS Protected Local Store Helpers

    #if os(macOS)
    private static func kcGet(service: String, key: String) -> Data? {
        MacLocalVaultStore.getData(service: service, key: key)
    }

    private static func kcSet(service: String, key: String, data: Data?) {
        MacLocalVaultStore.setData(service: service, key: key, data: data)
    }

    private static func kcDelete(service: String, key: String) {
        MacLocalVaultStore.delete(service: service, key: key)
    }
    #else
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
    #endif
}

#if os(macOS)
/// Owner-only (`0700` dir / `0600` file) Application Support credential store for macOS.
/// Avoids legacy macOS file-keychain `SecItem*` ACL password prompts on ad-hoc-signed builds
/// while keeping tokens isolated to the signed-in macOS user account and surviving app updates.
enum MacLocalVaultStore {
    private static let lock = NSLock()

    static func getData(service: String, key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        let dict = readServiceMap(service: service)
        guard let base64 = dict[key] else { return nil }
        return Data(base64Encoded: base64)
    }

    static func setData(service: String, key: String, data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        var dict = readServiceMap(service: service)
        if let data {
            dict[key] = data.base64EncodedString()
        } else {
            dict.removeValue(forKey: key)
        }
        writeServiceMap(dict, service: service)
    }

    static func delete(service: String, key: String) {
        setData(service: service, key: key, data: nil)
    }

    private static func vaultFileURL(for service: String) -> URL {
        let appSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("SmartTube/Vault", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let safeName = service.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_") ? ch : "_"
        }
        return dir.appendingPathComponent("\(String(safeName)).json")
    }

    private static func readServiceMap(service: String) -> [String: String] {
        let url = vaultFileURL(for: service)
        guard let raw = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode([String: String].self, from: raw)
        else { return [:] }
        return decoded
    }

    private static func writeServiceMap(_ map: [String: String], service: String) {
        let url = vaultFileURL(for: service)
        if map.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let encoded = try? JSONEncoder().encode(map) else { return }
        try? encoded.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
#endif
