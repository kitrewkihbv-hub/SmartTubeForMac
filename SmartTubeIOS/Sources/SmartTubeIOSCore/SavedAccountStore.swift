import CryptoKit
import Foundation
import Security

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
/// Keychain storage with one-way migration from the old Base64 JSON vault.
/// The name is retained for TokenManager/SavedAccountStore call-site compatibility.
/// Keychain failures never cause credentials to be written back to plaintext.
enum MacLocalVaultStore {
    private static let lock = NSLock()

    static func getData(service: String, key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard migrateLegacyService(service) else { return nil }
        return readKeychain(service: service, key: key).data
    }

    static func setData(service: String, key: String, data: Data?) {
        guard let data else {
            delete(service: service, key: key)
            return
        }
        lock.lock()
        defer { lock.unlock() }
        // Saving the current session must not depend on migrating older entries.
        // If migration fails, its file remains intact for a later retry.
        _ = migrateLegacyService(service)
        _ = writeKeychain(service: service, key: key, data: data)
    }

    static func delete(service: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        // Remove the legacy entry too, so a later migration cannot resurrect it.
        // Do not copy remaining credentials back into a new plaintext file.
        let url = legacyFileURL(service: service)
        if FileManager.default.fileExists(atPath: url.path) {
            guard migrateLegacyService(service) else { return }
        }
        SecItemDelete(query(service: service, key: key) as CFDictionary)
    }

    private static func query(service: String, key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private static func readKeychain(service: String, key: String) -> (status: OSStatus, data: Data?) {
        var request = query(service: service, key: key)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        return (status, status == errSecSuccess ? result as? Data : nil)
    }

    private static func writeKeychain(service: String, key: String, data: Data) -> Bool {
        let request = query(service: service, key: key)
        let attributes: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = request
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        let saved = readKeychain(service: service, key: key)
        return saved.status == errSecSuccess && saved.data == data
    }

    private static func legacyFileURL(service: String) -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let safeName = service.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_") ? ch : "_"
        }
        return appSupport.appendingPathComponent("SmartTube/Vault", isDirectory: true)
            .appendingPathComponent("\(String(safeName)).json")
    }

    private static func migrateLegacyService(_ service: String) -> Bool {
        let url = legacyFileURL(service: service)
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let raw = try? Data(contentsOf: url),
            let entries = try? JSONDecoder().decode([String: String].self, from: raw)
        else { return false }
        return migrateEntries(entries, read: { key in
            let result = readKeychain(service: service, key: key)
            if result.status == errSecItemNotFound { return .missing }
            guard result.status == errSecSuccess, let data = result.data else { return .failure }
            return .stored(data)
        }, write: { key, data in
            writeKeychain(service: service, key: key, data: data)
        }, removeLegacy: {
            do {
                try FileManager.default.removeItem(at: url)
                return true
            } catch { return false }
        })
    }

    enum MigrationRead {
        case missing
        case stored(Data)
        case failure
    }

    /// Dependency-injected migration policy, also exercised without a real Keychain.
    /// Existing Keychain entries win over stale legacy values after a partial retry.
    static func migrateEntries(
        _ entries: [String: String],
        read: (String) -> MigrationRead,
        write: (String, Data) -> Bool,
        removeLegacy: () -> Bool
    ) -> Bool {
        for (key, encoded) in entries {
            guard let data = Data(base64Encoded: encoded) else { return false }
            switch read(key) {
            case .failure: return false
            case .stored: continue
            case .missing:
                guard write(key, data), case .stored(let saved) = read(key), saved == data else { return false }
            }
        }
        // Only remove the file once every entry has a readable Keychain copy.
        return removeLegacy()
    }
}
#endif
