#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacSettingsCategory

enum MacSettingsCategory: String, CaseIterable, Identifiable {
    case accounts
    case appearance
    case feedLayout
    case watchAndChat
    case playerAndPiP
    case sponsorBlock
    case deArrow
    case privacyAndSync
    case backupAndReset
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accounts: return "Accounts & Channels"
        case .appearance: return "Appearance & Colors"
        case .feedLayout: return "Feed & De-Clutter"
        case .watchAndChat: return "Watch Page & Chat"
        case .playerAndPiP: return "Player, PiP & Audio"
        case .sponsorBlock: return "SponsorBlock"
        case .deArrow: return "DeArrow"
        case .privacyAndSync: return "Privacy, History & Sync"
        case .backupAndReset: return "Profiles, Backup & Reset"
        case .about: return "Shortcuts & About"
        }
    }

    var subtitle: String {
        switch self {
        case .accounts: return "Multi-account vault & Brand channels"
        case .appearance: return "Default player, custom wallpaper, Morphe colors & OLED"
        case .feedLayout: return "Hide Shorts, watched, metadata & shelves"
        case .watchAndChat: return "Theater, Ambient, RYD & Chat Viewer"
        case .playerAndPiP: return "Engine, External Player, PiP, audio & speeds"
        case .sponsorBlock: return "Auto-skip sponsor, intro & filler segments"
        case .deArrow: return "Community titles & un-clickbait thumbnails"
        case .privacyAndSync: return "Watch history, iCloud sync & PIN lock"
        case .backupAndReset: return "Export & import settings JSON"
        case .about: return "Keyboard shortcuts, diagnostics & version"
        }
    }

    var icon: String {
        switch self {
        case .accounts: return "person.2.crop.square.stack.fill"
        case .appearance: return "paintpalette.fill"
        case .feedLayout: return "sparkles.rectangle.stack.fill"
        case .watchAndChat: return "play.rectangle.on.rectangle.fill"
        case .playerAndPiP: return "pip.fill"
        case .sponsorBlock: return "shield.lefthalf.filled"
        case .deArrow: return "wand.and.stars"
        case .privacyAndSync: return "lock.shield.fill"
        case .backupAndReset: return "arrow.up.arrow.down.square"
        case .about: return "info.circle.fill"
        }
    }

    var safeIcon: String {
        if self == .backupAndReset { return "externaldrive.fill.badge.timemachine" }
        return icon
    }
}

// MARK: - SearchableSettingItem

struct SearchableSettingItem: Identifiable {
    let id: String
    let title: String
    let description: String
    let keywords: [String]
    let category: MacSettingsCategory
}

// MARK: - MacSettingsSplitView

struct MacSettingsSplitView: View {
    @Binding var parentalControlsSheetMode: ParentalControlsMode?
    @Binding var reportSent: Bool

    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedCategory: MacSettingsCategory = .appearance
    @State private var searchQuery: String = ""

    private static let searchableCatalog: [SearchableSettingItem] = [
        SearchableSettingItem(
            id: "accounts.multi", title: "Switch Accounts & Add Google Account",
            description: "Switch between multiple YouTube/Google accounts and Brand channels without signing out.",
            keywords: ["account", "login", "sign in", "switch", "channel", "brand", "profile", "multi", "google"],
            category: .accounts
        ),
        SearchableSettingItem(
            id: "appearance.theme", title: "Color Scheme & Surface Style (OLED Black)",
            description: "System/Light/Dark mode plus Pure OLED Black, Midnight Slate, or Warm Charcoal surfaces.",
            keywords: ["theme", "dark", "light", "oled", "black", "amoled", "surface", "slate", "background"],
            category: .appearance
        ),
        SearchableSettingItem(
            id: "appearance.defaultPlayer", title: "Default Video Player (Google Player vs YouTube Player)",
            description:
                "Choose whether videos open by default in the Ad-Free Google Player (with Subtitles, Locked HD & Now Playing) or the YouTube Player.",
            keywords: [
                "default player", "default", "google", "google player", "youtube", "youtube player",
                "iframe", "engine", "subtitles", "cc", "now playing",
            ],
            category: .appearance
        ),
        SearchableSettingItem(
            id: "appearance.wallpaper", title: "Custom App Background & Wallpaper",
            description:
                "Upload any custom photo/wallpaper or choose an atmospheric preset with adjustable blur and dimming.",
            keywords: [
                "background", "custom background", "wallpaper", "image", "photo", "blur", "dimming", "aurora",
            ],
            category: .appearance
        ),
        SearchableSettingItem(
            id: "appearance.hex", title: "Custom Accent Color & Hex Picker",
            description: "Custom RGB/Hex accent color or Morphe preset swatch across buttons, tabs, and badges.",
            keywords: ["color", "accent", "hex", "tint", "morphe", "palette", "pink", "purple", "red", "cyan"],
            category: .appearance
        ),
        SearchableSettingItem(
            id: "appearance.density", title: "Grid Columns, Card Corners & UI Density",
            description: "Desktop video grid column count (Auto or 1–6), corner radius, and compact/spacious spacing.",
            keywords: ["grid", "columns", "density", "compact", "spacious", "corner", "rounded", "sharp", "thumbnail"],
            category: .appearance
        ),
        SearchableSettingItem(
            id: "feed.shorts", title: "Hide YouTube Shorts, Live Streams & Premieres",
            description: "Hide Shorts shelves, live Shorts, and upcoming premieres across Home, Search, and Watch.",
            keywords: ["shorts", "hide", "live", "premieres", "clutter", "clean", "shelf"],
            category: .feedLayout
        ),
        SearchableSettingItem(
            id: "feed.watched", title: "Hide Watched Videos & Metadata De-Clutter",
            description: "Hide watched videos above your threshold, or hide view counts, avatars, dates, and badges.",
            keywords: ["watched", "threshold", "views", "avatars", "date", "duration", "zen", "hover", "sections"],
            category: .feedLayout
        ),
        SearchableSettingItem(
            id: "watch.layout", title: "Theater Mode, Ambient Glow & ReturnYouTubeDislike",
            description: "Default Theater mode, cinema ambient glow, auto-expand description, and RYD dislike counts.",
            keywords: ["theater", "ambient", "glow", "dislike", "ryd", "description", "watch"],
            category: .watchAndChat
        ),
        SearchableSettingItem(
            id: "watch.chat", title: "Live Chat Viewer, Comments & Up Next Panel",
            description: "Toggle Live/Timed Chat Viewer, Up Next recommendations, Comments, and choose default tab.",
            keywords: ["chat", "live chat", "comments", "up next", "related", "panel", "sidebar"],
            category: .watchAndChat
        ),
        SearchableSettingItem(
            id: "player.engine", title: "Player Engine (Google Direct Player / IFrame) & External Player",
            description:
                "Switch between YouTube IFrame Player and fast Ad-Free Google HTML5 Direct Player, or open in Chrome, IINA, VLC, or mpv.",
            keywords: [
                "player", "changer", "external", "external player", "iina", "vlc", "mpv",
                "chrome", "browser", "engine", "iframe", "direct", "google", "html5", "ad-free",
            ],
            category: .playerAndPiP
        ),
        SearchableSettingItem(
            id: "player.audio", title: "Preferred Audio Language, Captions & Background Playback",
            description:
                "Choose preferred dubbed/original audio track language, subtitle language, Audio-Only mode, and Background Playback.",
            keywords: [
                "audio", "language", "english", "original", "captions", "subtitles",
                "background", "audio-only", "podcast",
            ],
            category: .playerAndPiP
        ),
        SearchableSettingItem(
            id: "player.pip", title: "Picture-in-Picture (PiP) & Mini-Player",
            description: "Floating always-on-top macOS PiP window, Auto-PiP on navigate away, and corner Mini-Player.",
            keywords: ["pip", "picture in picture", "floating", "miniplayer", "mini player", "window"],
            category: .playerAndPiP
        ),
        SearchableSettingItem(
            id: "player.speed", title: "Playback Speed (up to 4×), Quality, Video Fit & Controls Timeout",
            description:
                "Default quality, Video Fit/Fill, Hide Controls After timeout, extended speeds (0.25×–4.0×), seek intervals, H.264, and PO Token.",
            keywords: [
                "speed", "4x", "2x", "quality", "4k", "1080p", "video fit", "fill", "letterbox", "crop",
                "controls", "hide controls", "timeout", "seek", "autoplay", "loop", "shuffle", "h264", "po token",
            ],
            category: .playerAndPiP
        ),
        SearchableSettingItem(
            id: "sb.main", title: "SponsorBlock Category Auto-Skip & Whitelist",
            description: "Skip sponsors, intros, outros, self-promo, interaction reminders, and filler automatically.",
            keywords: ["sponsorblock", "sponsor", "skip", "intro", "outro", "ad", "whitelist", "exclude"],
            category: .sponsorBlock
        ),
        SearchableSettingItem(
            id: "dearrow.main", title: "DeArrow Crowdsourced Titles & Thumbnails",
            description: "Replace sensationalist clickbait titles and thumbnails with accurate community alternatives.",
            keywords: ["dearrow", "clickbait", "titles", "thumbnails"],
            category: .deArrow
        ),
        SearchableSettingItem(
            id: "privacy.main", title: "Watch History, iCloud Sync & Parental PIN Lock",
            description: "Pause or clear watch history, sync subscriptions via iCloud, and lock Settings with a PIN.",
            keywords: ["history", "clear", "icloud", "sync", "pin", "lock", "parental", "privacy"],
            category: .privacyAndSync
        ),
        SearchableSettingItem(
            id: "backup.json", title: "Export / Import Settings (.json) & Reset",
            description: "Save your entire theme & settings configuration to a JSON file or restore defaults.",
            keywords: ["export", "import", "json", "backup", "restore", "reset", "profile", "settings"],
            category: .backupAndReset
        ),
    ]

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingItems: [SearchableSettingItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        let terms = trimmedQuery.lowercased().split(separator: " ").map(String.init)
        return Self.searchableCatalog.filter { item in
            let haystack = (
                [item.title, item.description, item.category.title] + item.keywords
            ).joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    private var filteredCategories: [MacSettingsCategory] {
        guard !trimmedQuery.isEmpty else { return MacSettingsCategory.allCases }
        let matchedCats = Set(matchingItems.map(\.category))
        return MacSettingsCategory.allCases.filter { cat in
            matchedCats.contains(cat)
                || cat.title.localizedCaseInsensitiveContains(trimmedQuery)
                || cat.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
                .frame(width: 256)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !trimmedQuery.isEmpty {
                        searchResultsPane
                    } else {
                        categoryHeader(selectedCategory)
                        MacSettingsPaneContent(
                            category: selectedCategory,
                            parentalControlsSheetMode: $parentalControlsSheetMode,
                            reportSent: $reportSent
                        )
                    }
                }
                .padding(26)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .macPageCanvasBackground(store.settings, colorScheme: colorScheme)
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    // MARK: - Left Sidebar

    private var settingsSidebar: some View {
        VStack(spacing: 12) {
            // Title + Morphe badge
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.below.square.and.square.filled")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(store.settings.resolvedAccentColor)
                Text("Settings")
                    .font(.title3.weight(.bold))
                Spacer()
                Text("MORPHE")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(store.settings.resolvedAccentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(store.settings.resolvedAccentColor.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            // Instant Settings Search Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("Search settings…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .accessibilityIdentifier("settings.searchField")
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)

            // Category Navigation List
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(filteredCategories) { cat in
                        let isSelected = trimmedQuery.isEmpty && selectedCategory == cat
                        Button {
                            selectedCategory = cat
                            searchQuery = ""
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: cat.safeIcon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(width: 24, height: 24)
                                    .foregroundStyle(
                                        isSelected ? Color.white : store.settings.resolvedAccentColor
                                    )
                                    .background(
                                        isSelected
                                            ? store.settings.resolvedAccentColor
                                            : store.settings.resolvedAccentColor.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cat.title)
                                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(cat.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? store.settings.resolvedAccentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.category.\(cat.rawValue)")
                    }
                }
                .padding(.horizontal, 10)
            }

            Divider()

            // Quick Active Account Footer inside Settings Sidebar
            Button {
                selectedCategory = .accounts
                searchQuery = ""
            } label: {
                HStack(spacing: 10) {
                    let accountIcon = auth.isSignedIn
                        ? "person.crop.circle.fill.badge.checkmark"
                        : "person.crop.circle"
                    Circle()
                        .fill(store.settings.resolvedAccentColor.opacity(0.2))
                        .frame(width: 30, height: 30)
                        .overlay(
                            Image(systemName: accountIcon)
                                .font(.subheadline)
                                .foregroundStyle(store.settings.resolvedAccentColor)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(auth.isSignedIn ? (auth.accountName ?? "Signed In") : "Guest Mode")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(
                            auth.savedAccounts.count > 1
                                ? "\(auth.savedAccounts.count) accounts ready"
                                : "Manage accounts"
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(store.settings.elevatedCardBackground(for: colorScheme).opacity(0.65))
    }

    // MARK: - Header & Search Results

    private func categoryHeader(_ category: MacSettingsCategory) -> some View {
        HStack(spacing: 12) {
            Image(systemName: category.safeIcon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(store.settings.resolvedAccentColor.gradient, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.title2.weight(.bold))
                Text(category.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var searchResultsPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Search Results for “\(trimmedQuery)”")
                    .font(.title3.weight(.bold))
                Spacer()
                Text("\(matchingItems.count) matching \(matchingItems.count == 1 ? "group" : "groups")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if matchingItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No settings matched “\(trimmedQuery)”")
                        .font(.headline)
                    Text("Try searching for “OLED”, “hex”, “PiP”, “Shorts”, “dislike”, “account”, or “SponsorBlock”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(36)
            } else {
                ForEach(matchingItems) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.headline)
                                Text(item.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                selectedCategory = item.category
                                searchQuery = ""
                            } label: {
                                Label(item.category.title, systemImage: "arrow.right.circle.fill")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(store.settings.resolvedAccentColor)
                            .controlSize(.small)
                        }
                    }
                    .padding(14)
                    .background(
                        store.settings.elevatedCardBackground(for: colorScheme),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                }

                // Also inline the top matching category's live controls right underneath!
                if let topCat = matchingItems.first?.category {
                    Divider().padding(.vertical, 6)
                    Text("Live Controls — \(topCat.title)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                    MacSettingsPaneContent(
                        category: topCat,
                        parentalControlsSheetMode: $parentalControlsSheetMode,
                        reportSent: $reportSent
                    )
                }
            }
        }
    }
}
#endif
