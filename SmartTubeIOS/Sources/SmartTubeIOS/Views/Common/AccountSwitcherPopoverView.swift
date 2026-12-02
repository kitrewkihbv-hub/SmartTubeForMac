#if !os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - AccountSwitcherPopoverView

/// Multi-account switcher card & popover allowing 1-click switching between multiple
/// signed-in Google/YouTube accounts and Brand Channels without signing out.
public struct AccountSwitcherPopoverView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store

    @State private var showAddAccountSheet = false
    let isEmbeddedInSettings: Bool

    public init(isEmbeddedInSettings: Bool = false) {
        self.isEmbeddedInSettings = isEmbeddedInSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if auth.savedAccounts.isEmpty && !auth.isSignedIn {
                emptySignedOutState
            } else {
                accountsListSection
                if auth.isSignedIn && auth.channels.count > 1 {
                    brandChannelsSection
                }
                footerActionsSection
            }
        }
        .padding(isEmbeddedInSettings ? 0 : 16)
        .frame(minWidth: isEmbeddedInSettings ? nil : 330)
        .sheet(isPresented: $showAddAccountSheet) {
            SignInView()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        let count = auth.savedAccounts.count
        let subtitle: String = count == 0
            ? "Sign in to sync subscriptions, playlists & Watch Later"
            : "\(count) saved \(count == 1 ? "account" : "accounts") — switch instantly"

        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Accounts & Channels")
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                if auth.isSignedIn {
                    auth.prepareAddAnotherAccount()
                }
                showAddAccountSheet = true
            } label: {
                Label("Add Account", systemImage: "person.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(store.settings.resolvedAccentColor)
            .controlSize(.small)
            .accessibilityIdentifier("settings.signInButton")
        }
    }

    // MARK: - Empty State

    private var emptySignedOutState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(store.settings.resolvedAccentColor)
            Text("Currently browsing in Guest Mode")
                .font(.subheadline.weight(.semibold))
            Text("Add one or more Google/YouTube accounts to switch profiles anytime without signing out.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Saved Accounts Vault

    private var accountsListSection: some View {
        VStack(spacing: 8) {
            ForEach(auth.savedAccounts) { account in
                accountRowView(for: account)
            }
        }
    }

    private func accountRowView(for account: SavedAccount) -> some View {
        let isActive: Bool = auth.isSignedIn && auth.activeAccountId == account.id
        let accent: Color = store.settings.resolvedAccentColor
        let rowBg: Color = isActive ? accent.opacity(0.10) : Color.primary.opacity(0.05)
        let borderCol: Color = isActive ? accent.opacity(0.45) : Color.clear
        let secondaryLine: String? = {
            if account.primaryName != account.displayName && !account.primaryName.isEmpty {
                return account.primaryName
            }
            if let ch = account.channels.first(where: { $0.pageId == account.activePageId }) {
                return ch.isPrimary ? "Primary Channel" : "Brand Channel · \(ch.name)"
            }
            return nil
        }()

        return HStack(spacing: 12) {
            Button {
                auth.switchToAccount(account)
            } label: {
                HStack(spacing: 12) {
                    accountAvatar(
                        urlString: account.resolvedAvatarURL?.absoluteString,
                        name: account.displayName
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(account.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if isActive {
                                Text("ACTIVE")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(accent, in: Capsule())
                            }
                        }
                        if let secondaryLine {
                            Text(secondaryLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accent)
                    } else {
                        Text("Switch")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                auth.removeSavedAccount(id: account.id)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .help("Remove saved account from vault")
        }
        .padding(10)
        .background(rowBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(borderCol, lineWidth: 1)
        )
    }

    // MARK: - Brand Channels

    private var brandChannelsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CHANNELS ON THIS ACCOUNT")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            ForEach(auth.channels) { channel in
                channelRowView(for: channel)
            }
        }
    }

    private func channelRowView(for channel: YouTubeChannel) -> some View {
        let isSelected: Bool = channel.pageId == auth.activePageId
        let accent: Color = store.settings.resolvedAccentColor
        let rowBg: Color = isSelected ? accent.opacity(0.08) : Color.primary.opacity(0.03)

        return Button {
            auth.selectChannel(channel)
        } label: {
            HStack(spacing: 10) {
                accountAvatar(
                    urlString: channel.avatarURL?.absoluteString,
                    name: channel.name,
                    size: 28
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(channel.name)
                        .font(.caption.weight(.semibold))
                    Text(channel.isPrimary ? "Primary Channel" : "Brand Account")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(rowBg, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerActionsSection: some View {
        HStack {
            if auth.isSignedIn {
                Button("Use Guest Mode") {
                    auth.signOut()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Spacer()
            if auth.savedAccounts.count > 1 {
                Button("Remove All Accounts", role: .destructive) {
                    auth.signOutAllAccounts()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
            }
        }
    }

    private func accountAvatar(urlString: String?, name: String, size: CGFloat = 36) -> some View {
        let resolvedURL = urlString.flatMap(URL.init(string:))
        let accent = store.settings.resolvedAccentColor
        return AsyncImage(url: resolvedURL) { phase in
            if case .success(let img) = phase {
                img.resizable().scaledToFill()
            } else {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Text(String(name.prefix(1)).uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
#endif
