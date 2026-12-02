#if os(macOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacSidebarDestination

enum MacSidebarDestination: String, Hashable, Identifiable {
    case home
    case subscriptions
    case library
    case search
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .subscriptions: return "Subscriptions"
        case .library: return "Library"
        case .search: return "Search Results"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .subscriptions: return "rectangle.stack.person.crop"
        case .library: return "books.vertical"
        case .search: return "magnifyingglass"
        case .settings: return "slider.horizontal.3"
        }
    }

    var activeIcon: String {
        switch self {
        case .home: return "house.fill"
        case .subscriptions: return "rectangle.stack.person.crop.fill"
        case .library: return "books.vertical.fill"
        case .search: return "magnifyingglass"
        case .settings: return "slider.horizontal.3"
        }
    }
}

// MARK: - MacTopSearchBarView

/// Persistent YouTube-desktop top bar on macOS featuring an omnipresent Search Bar
/// (with live autocomplete, recent history, URL paste-to-play, and ⌘K shortcut),
/// quick Morphe theme studio popover, and 1-click Multi-Account Switcher.
struct MacTopSearchBarView: View {
    @Bindable var searchVM: SearchViewModel
    @Bindable var coordinator: MacPlayerCoordinator
    @Binding var selectedDestination: MacSidebarDestination

    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.colorScheme) private var colorScheme

    @FocusState private var isSearchFocused: Bool
    @State private var showSuggestionsPopover = false
    @State private var showAccountPopover = false
    @State private var showQuickMorphePopover = false
    @State private var showCustomTitlePopover = false

    var body: some View {
        HStack(spacing: 16) {
            leadingNavigationArea
                .frame(minWidth: 150, alignment: .leading)

            Spacer(minLength: 8)

            centerSearchPill
                .frame(maxWidth: 560)

            Spacer(minLength: 8)

            trailingQuickControls
                .frame(minWidth: 170, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(
            store.settings.surfaceBackground(for: colorScheme)
                .overlay(alignment: .bottom) {
                    Divider().opacity(0.6)
                }
        )
        // Invisible ⌘K keyboard shortcut button to focus search from anywhere in the app
        .background {
            Button("") {
                isSearchFocused = true
                showSuggestionsPopover = true
            }
            .keyboardShortcut("k", modifiers: [.command])
            .opacity(0)
            .allowsHitTesting(false)
        }
        .task(id: searchVM.query) {
            await searchVM.updateSuggestions(for: searchVM.query)
        }
    }

    // MARK: - Leading Area

    @ViewBuilder
    private var leadingNavigationArea: some View {
        if coordinator.presentation == .watchPage, !coordinator.isFullWindowCinema {
            HStack(spacing: 8) {
                Button {
                    coordinator.minimizeOrNavigateAway(settings: store.settings)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                        Text("Browse")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Minimize video and return to browsing")

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        coordinator.isTheaterMode.toggle()
                    }
                } label: {
                    Image(systemName: "rectangle.inset.filled")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(coordinator.isTheaterMode ? .white : .primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            coordinator.isTheaterMode
                                ? store.settings.resolvedAccentColor
                                : Color.primary.opacity(0.07),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle Theater Mode")

                Button {
                    coordinator.toggleTrueFullscreen()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                        Text("Fullscreen")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Enter Fullscreen (F)")

                if store.settings.pipEnabled {
                    Button {
                        coordinator.togglePiP()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: coordinator.isAnyPiPActive ? "pip.exit" : "pip.enter")
                                .font(.system(size: 12, weight: .semibold))
                            Text(store.settings.macPiPMode == .systemPiP ? "macOS PiP" : "App PiP")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(coordinator.isAnyPiPActive ? .white : .primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            coordinator.isAnyPiPActive
                                ? store.settings.resolvedAccentColor
                                : Color.primary.opacity(0.07),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open macOS Native System PiP") {
                            coordinator.togglePiP(preferredMode: .systemPiP)
                        }
                        Button("Open SmartTube App PiP Window") {
                            coordinator.togglePiP(preferredMode: .appFloatingWindow)
                        }
                    }
                    .help("Picture-in-Picture (\(store.settings.macPiPMode.rawValue)) — Right-click to pick mode")
                }
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: selectedDestination.activeIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(store.settings.resolvedAccentColor)
                Text(selectedDestination.title)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Center Search Pill

    private var centerSearchPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSearchFocused ? store.settings.resolvedAccentColor : .secondary)

            TextField("Search YouTube or paste video URL…", text: $searchVM.query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .focused($isSearchFocused)
                .accessibilityIdentifier("global.topSearchField")
                .onTapGesture {
                    showSuggestionsPopover = true
                }
                .onSubmit {
                    submitQuery(searchVM.query)
                }

            if !searchVM.query.isEmpty {
                Button {
                    searchVM.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else if !isSearchFocused {
                Text("⌘K")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            }

            Button {
                submitQuery(searchVM.query)
            } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(store.settings.resolvedAccentColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(searchVM.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(searchVM.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(
            store.settings.elevatedCardBackground(for: colorScheme),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isSearchFocused
                        ? store.settings.resolvedAccentColor.opacity(0.85)
                        : Color.primary.opacity(0.12),
                    lineWidth: isSearchFocused ? 1.5 : 1
                )
        )
        .popover(isPresented: $showSuggestionsPopover, arrowEdge: .bottom) {
            suggestionsDropdown
        }
        .onChange(of: isSearchFocused) { _, focused in
            if focused {
                showSuggestionsPopover = true
            }
        }
    }

    private var suggestionsDropdown: some View {
        VStack(alignment: .leading, spacing: 6) {
            let matchingHistory = Array(searchVM.filteredHistory.prefix(4))
            if !matchingHistory.isEmpty {
                HStack {
                    Text("RECENT SEARCHES")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") {
                        searchVM.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)

                ForEach(matchingHistory) { item in
                    HStack {
                        Button {
                            searchVM.query = item.query
                            submitQuery(item.query)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(item.query)
                                    .font(.subheadline)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            searchVM.removeHistoryEntry(item.query)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }

                Divider().padding(.vertical, 2)
            }

            Text(searchVM.query.isEmpty ? "EXPLORE TOPICS" : "SUGGESTIONS")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)

            ForEach(Array(searchVM.suggestions.prefix(7)), id: \.self) { term in
                Button {
                    searchVM.query = term
                    submitQuery(term)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(term)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.001))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .frame(width: 440)
    }

    // MARK: - Trailing Controls (PiP / Morphe Swatch / Multi-Account Switcher)

    private var trailingQuickControls: some View {
        HStack(spacing: 10) {
            // Custom Top-Right Brand Title Badge (click to edit to anything you want!)
            if !store.settings.customHeaderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    showCustomTitlePopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        if let iconImg = MacAppIconManager.shared.previewImage(
                            for: store.settings.macAppIconPreset,
                            settings: store.settings
                        ) {
                            Image(nsImage: iconImg)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 18, height: 18)
                        }
                        Text(store.settings.customHeaderTitle)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .frame(maxWidth: 140)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Click to customize your top title & app icon")
                .popover(isPresented: $showCustomTitlePopover, arrowEdge: .bottom) {
                    customTitleQuickEditor
                }
            }

            if coordinator.currentVideo != nil && coordinator.presentation != .watchPage {
                Button {
                    coordinator.expandToWatchPage()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(store.settings.resolvedAccentColor)
                        Text("Watching")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(store.settings.resolvedAccentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Return to Active Watch Page")
            }

            // Quick Morphe Theme & Color Studio Popover
            Button {
                showQuickMorphePopover.toggle()
            } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(store.settings.resolvedAccentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Quick Morphe Theme & Color Picker")
            .popover(isPresented: $showQuickMorphePopover, arrowEdge: .bottom) {
                quickMorpheMiniStudio
            }

            // Direct Settings Button (always visible even when sidebar is collapsed; ⌘,)
            let isOnSettings = coordinator.presentation != .watchPage && selectedDestination == .settings
            Button {
                selectedDestination = .settings
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isOnSettings ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Settings")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(isOnSettings ? .white : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    isOnSettings ? store.settings.resolvedAccentColor : Color.primary.opacity(0.07),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Open SmartTube & Morphe Settings (⌘,)")
            .accessibilityIdentifier("global.settingsButton")

            // Multi-Account Switcher Pill
            Button {
                showAccountPopover.toggle()
            } label: {
                HStack(spacing: 7) {
                    AsyncImage(url: auth.accountAvatarURL) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Circle()
                                .fill(store.settings.resolvedAccentColor)
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                )
                        }
                    }
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())

                    Text(
                        auth.isSignedIn
                            ? (auth.activeChannel?.name ?? auth.accountName ?? "Account")
                            : "Sign In"
                    )
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 105)

                    if auth.savedAccounts.count > 1 {
                        Text("\(auth.savedAccounts.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(store.settings.resolvedAccentColor, in: Capsule())
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 5)
                .padding(.trailing, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("global.accountSwitcherButton")
            .popover(isPresented: $showAccountPopover, arrowEdge: .bottom) {
                AccountSwitcherPopoverView()
            }
        }
    }

    private var quickMorpheMiniStudio: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 12) {
            Text("Morphe Quick Appearance")
                .font(.subheadline.weight(.bold))

            Picker("Mode", selection: $store.settings.themeName) {
                ForEach(AppSettings.ThemeName.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Picker("Surface", selection: $store.settings.surfaceStyle) {
                ForEach(AppSettings.SurfaceStyle.allCases, id: \.self) { s in
                    Text(s.displayName).tag(s)
                }
            }
            .font(.caption)

            HStack(spacing: 8) {
                ForEach(MorpheColorPreset.presets.prefix(6)) { preset in
                    Button {
                        store.settings.useCustomAccentColor = true
                        store.settings.customAccentHex = preset.hex
                    } label: {
                        Circle()
                            .fill(preset.color)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(preset.name)
                }
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { Color(hex: store.settings.customAccentHex) ?? .red },
                        set: { c in
                            store.settings.useCustomAccentColor = true
                            if let hex = c.toHexString() {
                                store.settings.customAccentHex = hex
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }

            Toggle("Hide Shorts", isOn: $store.settings.hideShorts)
                .font(.caption)
            Toggle("Ambient Cinema Glow", isOn: $store.settings.ambientModeEnabled)
                .font(.caption)

            VStack(alignment: .leading, spacing: 4) {
                Text("Top Header Title")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Say whatever you want…", text: $store.settings.customHeaderTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
            }

            Divider()

            Button {
                showQuickMorphePopover = false
                selectedDestination = .settings
            } label: {
                HStack {
                    Image(systemName: "gearshape.fill")
                    Text("Open All Settings…")
                    Spacer()
                    Text("⌘,")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.weight(.semibold))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 265)
    }

    private var customTitleQuickEditor: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 10) {
            Text("Customize Top Title")
                .font(.subheadline.weight(.bold))
            TextField("Type anything (or clear to hide)…", text: $store.settings.customHeaderTitle)
                .textFieldStyle(.roundedBorder)
                .frame(width: 225)
            HStack(spacing: 8) {
                Button("Reset") {
                    store.settings.customHeaderTitle = "SmartTube"
                }
                .controlSize(.small)
                Button("Hide") {
                    store.settings.customHeaderTitle = ""
                    showCustomTitlePopover = false
                }
                .controlSize(.small)
                Spacer()
                Button("Done") {
                    showCustomTitlePopover = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    // MARK: - Search / Direct URL Submission

    private func submitQuery(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        showSuggestionsPopover = false
        isSearchFocused = false

        if let extractedVideoId = extractYouTubeVideoID(from: trimmed) {
            searchVM.query = ""
            coordinator.open(
                video: Video(id: extractedVideoId, title: "", channelTitle: ""),
                api: api,
                settings: store.settings,
                authToken: auth.accessToken,
                sapisid: auth.sapisid
            )
            return
        }

        if coordinator.presentation == .watchPage {
            coordinator.minimizeOrNavigateAway(settings: store.settings)
        }
        searchVM.query = trimmed
        selectedDestination = .search
        searchVM.search()
    }

    private func extractYouTubeVideoID(from text: String) -> String? {
        guard let url = URL(string: text), let host = url.host?.lowercased() else { return nil }
        if host.contains("youtu.be") {
            let id = url.pathComponents.dropFirst().first ?? ""
            return id.count == 11 ? id : nil
        }
        if host.contains("youtube.com") {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
                v.count == 11
            {
                return v
            }
            let parts = url.pathComponents
            if let shortsIdx = parts.firstIndex(of: "shorts"), shortsIdx + 1 < parts.count {
                let id = parts[shortsIdx + 1]
                return id.count == 11 ? id : nil
            }
        }
        return nil
    }
}
#endif
