import Foundation
import SmartTubeIOSCore

// MARK: - Multi-Account Management (Switch Accounts Without Signing Out)

extension AuthService {

    /// Syncs the currently signed-in OAuth session into `savedAccounts` and persists it to Keychain.
    func syncCurrentSessionToVault() {
        guard let refresh = refreshToken, !refresh.isEmpty else { return }
        let primaryChannel = channels.first(where: \.isPrimary)
        let resolvedPrimaryName = primaryChannel?.name ?? accountName ?? "YouTube Account"
        let resolvedPrimaryAvatar = primaryChannel?.avatarURL ?? accountAvatarURL
        let resolvedActiveName = accountName ?? resolvedPrimaryName
        let resolvedActiveAvatar = accountAvatarURL ?? resolvedPrimaryAvatar

        let accountId: String
        if let existingId = activeAccountId, !isAddingAnotherAccount,
            savedAccounts.contains(where: { $0.id == existingId })
        {
            accountId = existingId
        } else if let matchedByRefresh = savedAccounts.first(where: { $0.refreshToken == refresh }) {
            accountId = matchedByRefresh.id
        } else {
            accountId = SavedAccount.makeIdentifier(
                gaiaId: gaiaId,
                primaryName: primaryChannel?.name ?? accountName,
                refreshToken: refresh
            )
        }

        let updated = SavedAccount(
            id: accountId,
            primaryName: resolvedPrimaryName,
            primaryAvatarURL: resolvedPrimaryAvatar,
            activeName: resolvedActiveName,
            activeAvatarURL: resolvedActiveAvatar,
            accessToken: accessToken,
            refreshToken: refresh,
            tokenExpiry: tokenExpiry,
            sapisid: sapisid,
            gaiaId: gaiaId,
            activePageId: activePageId,
            channels: channels,
            lastUsedAt: Date()
        )

        var list = savedAccounts
        if let idx = list.firstIndex(where: { $0.id == accountId }) {
            list[idx] = updated
        } else {
            list.insert(updated, at: 0)
        }
        list.sort { $0.lastUsedAt > $1.lastUsedAt }
        savedAccounts = list
        activeAccountId = accountId
        isAddingAnotherAccount = false
        previousAccountBeforeAdd = nil
        SavedAccountStore.saveAccounts(list)
        SavedAccountStore.saveActiveAccountId(accountId)
    }

    /// Switches the active YouTube account in-place without signing out of any saved accounts.
    public func switchToAccount(_ account: SavedAccount, pageIdOverride: String? = nil) {
        if isSignedIn {
            syncCurrentSessionToVault()
        }
        pollTask?.cancel()
        pollTask = nil
        tokenRefreshTask?.cancel()
        tokenRefreshTask = nil

        let targetPageId = pageIdOverride ?? account.activePageId
        let targetChannel = account.channels.first { $0.pageId == targetPageId }

        activeAccountId = account.id
        refreshToken = account.refreshToken
        tokenExpiry = account.tokenExpiry
        if let expiry = account.tokenExpiry, expiry <= Date() {
            accessToken = nil
        } else {
            accessToken = account.accessToken
        }
        sapisid = account.sapisid
        gaiaId = account.gaiaId
        channels = account.channels
        activePageId = targetPageId
        ActiveChannel.shared.set(pageId: targetPageId)

        if let targetChannel {
            accountName = targetChannel.name
            accountAvatarURL = targetChannel.avatarURL
        } else {
            accountName = account.activeName
            accountAvatarURL = account.activeAvatarURL
        }

        isSignedIn = true
        pendingActivation = nil
        isAddingAnotherAccount = false
        previousAccountBeforeAdd = nil
        saveToKeychain()

        if accessToken == nil {
            Task {
                await self.refreshIfNeeded()
                try? await self.fetchUserInfo()
                await self.fetchYouTubeWebCookies()
            }
        } else {
            scheduleProactiveRefresh()
            Task {
                if self.channels.isEmpty {
                    try? await self.fetchUserInfo()
                }
                await self.fetchYouTubeWebCookies()
            }
        }

        NotificationCenter.default.post(name: .activeChannelDidChange, object: nil)
        authLog.notice("switchToAccount() — switched to \(self.accountName ?? "account")")
    }

    /// Prepares `AuthService` to add an additional Google/YouTube account via `SignInView`
    /// while preserving all currently signed-in accounts in `savedAccounts`.
    public func prepareAddAnotherAccount() {
        syncCurrentSessionToVault()
        if let activeId = activeAccountId {
            previousAccountBeforeAdd = savedAccounts.first { $0.id == activeId }
        }
        pollTask?.cancel()
        pollTask = nil
        tokenRefreshTask?.cancel()
        tokenRefreshTask = nil

        isAddingAnotherAccount = true
        activeAccountId = nil
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        sapisid = nil
        gaiaId = nil
        accountName = nil
        accountAvatarURL = nil
        channels = []
        activePageId = nil
        ActiveChannel.shared.set(pageId: nil)
        isSignedIn = false
        pendingActivation = nil
        error = nil
    }

    /// Restores the previously active account if the user dismisses "Add Another Account"
    /// before completing device activation.
    public func restorePreviousAccountAfterCancelledAdd() {
        guard isAddingAnotherAccount else { return }
        isAddingAnotherAccount = false
        let fallback = previousAccountBeforeAdd ?? savedAccounts.first
        previousAccountBeforeAdd = nil
        if let fallback {
            switchToAccount(fallback)
        }
    }

    /// Removes a specific saved account from the multi-account vault.
    /// If the removed account was active and another saved account exists, switches to it automatically.
    public func removeSavedAccount(id: String) {
        let wasActive = (activeAccountId == id)
        savedAccounts.removeAll { $0.id == id }
        SavedAccountStore.saveAccounts(savedAccounts)
        if wasActive {
            if let nextAccount = savedAccounts.first {
                switchToAccount(nextAccount)
            } else {
                signOut()
            }
        }
    }

    /// Signs out and removes every saved account from Keychain.
    public func signOutAllAccounts() {
        savedAccounts = []
        SavedAccountStore.clearAll()
        signOut()
    }
}
