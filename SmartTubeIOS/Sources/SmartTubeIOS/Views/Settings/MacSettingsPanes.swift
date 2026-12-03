#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacSettingsPaneContent

struct MacSettingsPaneContent: View {
    let category: MacSettingsCategory
    @Binding var parentalControlsSheetMode: ParentalControlsMode?
    @Binding var reportSent: Bool

    @Environment(SettingsStore.self) var store
    @Environment(\.colorScheme) var colorScheme

    @State var hexDraft: String = ""
    @State var poTokenURLDraft: String = ""
    @State var backupStatusMessage: String?

    var body: some View {
        Group {
            switch category {
            case .accounts:
                accountsPane
            case .appearance:
                appearancePane
            case .feedLayout:
                feedLayoutPane
            case .watchAndChat:
                watchAndChatPane
            case .playerAndPiP:
                playerAndPiPPane
            case .sponsorBlock:
                sponsorBlockPane
            case .deArrow:
                deArrowPane
            case .privacyAndSync:
                privacyAndSyncPane
            case .backupAndReset:
                backupAndResetPane
            case .about:
                aboutPane
            }
        }
        .onAppear {
            hexDraft = store.settings.customAccentHex
            poTokenURLDraft = store.settings.poTokenServiceURL?.absoluteString ?? ""
        }
    }

    // MARK: - 1. Accounts & Channels

    private var accountsPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard("Multi-Account Vault") {
                AccountSwitcherPopoverView(isEmbeddedInSettings: true)
            }
        }
    }

    // MARK: - 2. Appearance & Morphe Colors

    private var appearancePane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("Color Mode & Surface Theme") {
                settingsRow("Color Mode") {
                    Picker("Color Mode", selection: $store.settings.themeName) {
                        ForEach(AppSettings.ThemeName.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("settings.themeRow")
                }

                Divider()

                Text("Morphe Dark Surface Style")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    ForEach(AppSettings.SurfaceStyle.allCases, id: \.self) { style in
                        let isSelected = store.settings.surfaceStyle == style
                        let cardBg = isSelected
                            ? store.settings.resolvedAccentColor.opacity(0.16)
                            : Color.primary.opacity(0.05)
                        Button {
                            store.settings.surfaceStyle = style
                            if style != .defaultSurface && store.settings.themeName == .light {
                                store.settings.themeName = .dark
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(surfacePreviewColor(style))
                                    .frame(height: 36)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                                    )
                                Text(style.displayName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity)
                            .background(cardBg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(
                                        isSelected ? store.settings.resolvedAccentColor : Color.clear,
                                        lineWidth: 1.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            settingsCard("App Icon & Custom Top Title") {
                settingsRow("Top Header / Window Title") {
                    HStack(spacing: 8) {
                        TextField("Say whatever you want…", text: $store.settings.customHeaderTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                        Button("Reset") {
                            store.settings.customHeaderTitle = "SmartTube"
                        }
                        .controlSize(.small)
                        Button("Clear") {
                            store.settings.customHeaderTitle = ""
                        }
                        .controlSize(.small)
                    }
                }
                Text("Customizes both the macOS window titlebar text and the clickable top-right brand badge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider().padding(.vertical, 2)

                HStack {
                    Text("macOS Dock & App Icon")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        if MacAppIconManager.shared.pickAndSaveCustomIcon() {
                            store.settings.macAppIconPreset = .customImage
                            MacAppIconManager.shared.apply(settings: store.settings)
                        }
                    } label: {
                        Label("Upload Custom Image…", systemImage: "photo.badge.plus")
                    }
                    .controlSize(.small)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 108, maximum: 136), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(AppSettings.MacAppIconPreset.allCases, id: \.self) { preset in
                        let isSelected = store.settings.macAppIconPreset == preset
                        Button {
                            if preset == .customImage && !MacAppIconManager.shared.hasSavedCustomImage {
                                guard MacAppIconManager.shared.pickAndSaveCustomIcon() else { return }
                            }
                            store.settings.macAppIconPreset = preset
                            MacAppIconManager.shared.apply(settings: store.settings)
                        } label: {
                            VStack(spacing: 6) {
                                if let preview = MacAppIconManager.shared.previewImage(
                                    for: preset,
                                    settings: store.settings
                                ) {
                                    Image(nsImage: preview)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 52, height: 52)
                                } else {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.primary.opacity(0.08))
                                        .frame(width: 46, height: 46)
                                        .overlay(
                                            Image(systemName: "photo.badge.plus")
                                                .font(.title3)
                                                .foregroundStyle(.secondary)
                                        )
                                        .frame(width: 52, height: 52)
                                }
                                Text(preset.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity)
                            .background(
                                isSelected
                                    ? store.settings.resolvedAccentColor.opacity(0.16)
                                    : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? store.settings.resolvedAccentColor : Color.clear,
                                        lineWidth: 1.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if store.settings.macAppIconPreset == .customImage {
                    Toggle(
                        "Mask Custom Image to macOS Squircle",
                        isOn: $store.settings.customAppIconMaskSquircle
                    )
                }
            }

            settingsCard("Custom App Background & Wallpaper") {
                settingsRow("Background Preset") {
                    Picker("Background", selection: $store.settings.macBackgroundPreset) {
                        ForEach(AppSettings.MacBackgroundPreset.allCases, id: \.self) { preset in
                            HStack(spacing: 8) {
                                MacAppBackgroundView.previewSwatch(for: preset, token: store.settings.macBackgroundImageToken)
                                Text(preset.displayName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .tag(preset)
                        }
                    }
                    .frame(width: 260)
                }

                if store.settings.hasActiveMacBackground {
                    settingsRow("Background Dimming") {
                        Slider(
                            value: Binding(
                                get: { store.settings.macBackgroundDimming },
                                set: { store.settings.macBackgroundDimming = $0 }
                            ),
                            in: 0.10...0.92,
                            step: 0.05
                        )
                        .frame(width: 180)
                    }
                    settingsRow("Wallpaper Blur") {
                        Slider(
                            value: Binding(
                                get: { store.settings.macBackgroundBlur },
                                set: { store.settings.macBackgroundBlur = $0 }
                            ),
                            in: 0...32,
                            step: 1
                        )
                        .frame(width: 180)
                    }
                }

                Divider().padding(.vertical, 2)

                HStack {
                    Text("Custom Image")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        if MacBackgroundManager.shared.pickAndSaveCustomBackground() {
                            store.settings.macBackgroundPreset = .customImage
                            store.settings.macBackgroundImageToken &+= 1
                        }
                    } label: {
                        Label("Upload from Finder…", systemImage: "photo.badge.plus")
                    }
                    .controlSize(.small)
                    if store.settings.macBackgroundPreset == .customImage {
                        Button(role: .destructive) {
                            MacBackgroundManager.shared.clearCustomBackground()
                            store.settings.macBackgroundPreset = .none
                        } label: {
                            Label("Clear", systemImage: "trash")
                        }
                        .controlSize(.small)
                    }
                }

                Text("Upload any image from your Mac or pick a Morphe atmospheric preset. Background Dimming and Wallpaper Blur sliders adjust readability above the wallpaper.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            settingsCard("Morphe Accent Color & Custom Hex Studio") {
                Toggle("Use Custom Morphe Hex / RGB Color", isOn: $store.settings.useCustomAccentColor)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(MorpheColorPreset.presets) { preset in
                            let isChosen = store.settings.useCustomAccentColor
                                && store.settings.customAccentHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            Button {
                                store.settings.useCustomAccentColor = true
                                store.settings.customAccentHex = preset.hex
                                hexDraft = preset.hex
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 16, height: 16)
                                    Text(preset.name)
                                        .font(.caption.weight(.semibold))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isChosen ? preset.color.opacity(0.22) : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(isChosen ? preset.color : Color.clear, lineWidth: 1.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if store.settings.useCustomAccentColor {
                    HStack(spacing: 14) {
                        ColorPicker(
                            "Custom Color",
                            selection: Binding(
                                get: { Color(hex: store.settings.customAccentHex) ?? .red },
                                set: { newColor in
                                    if let hex = newColor.toHexString() {
                                        store.settings.customAccentHex = hex
                                        hexDraft = hex
                                    }
                                }
                            ),
                            supportsOpacity: false
                        )
                        Spacer()
                        HStack(spacing: 6) {
                            Text("HEX")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            TextField("#FF0033", text: $hexDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption.monospaced())
                                .frame(width: 96)
                                .onSubmit {
                                    if Color(hex: hexDraft) != nil {
                                        let normalized = hexDraft.hasPrefix("#") ? hexDraft : "#\(hexDraft)"
                                        store.settings.customAccentHex = normalized
                                    }
                                }
                        }
                    }
                } else {
                    settingsRow("Standard Accent Preset") {
                        Picker("Accent Color", selection: $store.settings.accentColor) {
                            ForEach(AppSettings.AccentColorChoice.allCases, id: \.self) { choice in
                                Text(choice.displayName).tag(choice)
                            }
                        }
                        .frame(width: 180)
                        .accessibilityIdentifier("settings.accentColorPicker")
                    }
                }
            }

            settingsCard("Layout Density, Corners & Grid") {
                Toggle("Auto-Fit Responsive Desktop Grid Columns", isOn: $store.settings.macAutoGridColumns)
                if !store.settings.macAutoGridColumns {
                    settingsRow("Fixed Desktop Video Grid Columns") {
                        Picker("Grid Columns", selection: $store.settings.macGridColumns) {
                            ForEach(AppSettings.availableMacGridColumnCounts, id: \.self) { count in
                                Text("\(count) Columns").tag(count)
                            }
                        }
                        .frame(width: 190)
                    }
                    settingsRow("Narrow Window Columns") {
                        Picker("Columns (Portrait)", selection: $store.settings.gridColumnsPortrait) {
                            ForEach(AppSettings.availableGridColumnCounts, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .frame(width: 120)
                        .accessibilityIdentifier("settings.gridColumnsPortraitPicker")
                    }
                    settingsRow("Wide Window Columns") {
                        Picker("Columns (Landscape)", selection: $store.settings.gridColumnsLandscape) {
                            ForEach(AppSettings.availableGridColumnCounts, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .frame(width: 120)
                        .accessibilityIdentifier("settings.gridColumnsLandscapePicker")
                    }
                }
                Toggle("Smooth Card Hover Elevation", isOn: $store.settings.cardHoverEffectsEnabled)
                settingsRow("Card Corner Style") {
                    Picker("Card Corner Style", selection: $store.settings.cardCornerStyle) {
                        ForEach(AppSettings.CardCornerStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                settingsRow("UI Spacing Density") {
                    Picker("UI Density", selection: $store.settings.uiDensity) {
                        ForEach(AppSettings.UIDensity.allCases, id: \.self) { d in
                            Text(d.displayName).tag(d)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                settingsRow("Thumbnail Style") {
                    Picker(
                        "Thumbnails",
                        selection: Binding<Int>(
                            get: {
                                if store.settings.compactThumbnails { return 2 }
                                return store.settings.highResThumbnails ? 1 : 0
                            },
                            set: { mode in
                                store.settings.compactThumbnails = (mode == 2)
                                store.settings.highResThumbnails = (mode == 1)
                            }
                        )
                    ) {
                        Text("Standard").tag(0)
                        Text("High Resolution").tag(1)
                        Text("Compact").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("settings.thumbnailStylePicker")
                }
            }
        }
    }

    // MARK: - 3. Feed & De-Clutter

    private var feedLayoutPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("Content Filtering") {
                Toggle("Hide YouTube Shorts Across All Feeds", isOn: $store.settings.hideShorts)
                    .accessibilityIdentifier("settings.hideShortsToggle")
                Toggle("Hide Live Shorts", isOn: $store.settings.hideLiveShorts)
                    .accessibilityIdentifier("settings.hideLiveShortsToggle")
                Toggle("Hide Upcoming Video Premieres", isOn: $store.settings.hideVideoPremieres)
                    .accessibilityIdentifier("settings.hideVideoPremieresToggle")
                Toggle("Hide Mixes & Radio Playlists in Feeds", isOn: $store.settings.hideMixesAndPlaylists)
                Toggle("Hide Watched Videos", isOn: $store.settings.hideWatchedVideos)
                    .accessibilityIdentifier("settings.hideWatchedVideosToggle")
                if store.settings.hideWatchedVideos {
                    HStack {
                        Text("Watched Threshold: \(Int(store.settings.hideWatchedThreshold * 100))%")
                            .font(.subheadline)
                        Slider(value: $store.settings.hideWatchedThreshold, in: 0.5...1.0, step: 0.05)
                            .accessibilityIdentifier("settings.hideWatchedThresholdStepper")
                    }
                }
                Toggle("Per-Device Local Recommendations", isOn: $store.settings.perDeviceRecommendationsEnabled)
                    .accessibilityIdentifier("settings.perDeviceRecommendationsToggle")
            }

            settingsCard("Card Metadata De-Clutter & Quick Actions") {
                Toggle(
                    "Show Hover Quick Actions (Queue / PiP) on Cards",
                    isOn: $store.settings.showQuickActionsOnHover
                )
                Toggle("Hide Channel Avatars on Video Cards", isOn: $store.settings.hideChannelAvatarInFeed)
                Toggle("Hide View Counts on Video Cards", isOn: $store.settings.hideViewCountInFeed)
                Toggle("Hide Publish Dates on Video Cards", isOn: $store.settings.hidePublishDateInFeed)
                Toggle("Hide Duration Badges on Thumbnails", isOn: $store.settings.hideDurationBadge)
                Toggle("Show Watch Progress Bar on Cards", isOn: $store.settings.showWatchProgressOnCards)
                Toggle("Zen Focus Mode (Hide Watch Distractions)", isOn: $store.settings.zenModeEnabled)
            }

            settingsCard("Sidebar Sections") {
                ForEach(BrowseSection.allSections) { section in
                    let isEnabled = store.settings.enabledSections.contains(section.type)
                    Toggle(
                        section.title,
                        isOn: Binding(
                            get: { isEnabled },
                            set: { newValue in
                                if newValue {
                                    if !store.settings.enabledSections.contains(section.type) {
                                        store.settings.enabledSections.append(section.type)
                                    }
                                } else if store.settings.enabledSections.count > 1 {
                                    store.settings.enabledSections.removeAll { $0 == section.type }
                                }
                            }
                        )
                    )
                }
            }
            if !store.settings.blockedChannels.isEmpty {
                settingsCard("Blocked Channels (\(store.settings.blockedChannels.count))") {
                    ForEach(
                        store.settings.blockedChannels.sorted(by: { $0.value < $1.value }),
                        id: \.key
                    ) { channelId, channelTitle in
                        HStack {
                            Text(channelTitle.isEmpty ? channelId : channelTitle)
                                .font(.subheadline)
                            Spacer()
                            Button("Unblock") {
                                store.settings.blockedChannels.removeValue(forKey: channelId)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Watch Page & Chat

    private var watchAndChatPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("YouTube Desktop Watch Layout") {
                Toggle("Start Videos in Wide Theater Mode by Default", isOn: $store.settings.defaultTheaterMode)
                Toggle("Ambient Cinema Glow Behind Video Player", isOn: $store.settings.ambientModeEnabled)
                Toggle("Auto-Expand Video Description", isOn: $store.settings.autoExpandDescription)
                Toggle("Show ReturnYouTubeDislike Counter", isOn: $store.settings.showReturnDislikeEstimate)
            }

            settingsCard("Chat Viewer, Up Next & Comments") {
                Toggle("Enable Live & Timed Chat Viewer Panel", isOn: $store.settings.showLiveChatPanel)
                Toggle("Show Related / Up Next Videos Panel", isOn: $store.settings.showRelatedVideosPanel)
                Toggle("Show Comments Section Below Description", isOn: $store.settings.showCommentsSection)
                settingsRow("Default Right-Side Panel Tab") {
                    Picker("Default Tab", selection: $store.settings.defaultRightPanelTab) {
                        ForEach(AppSettings.WatchRightPanelTab.allCases, id: \.self) { tab in
                            Text(tab.displayName).tag(tab)
                        }
                    }
                    .frame(width: 180)
                }
            }
        }
    }

    // MARK: - 5. Player, PiP & Audio

    private var playerAndPiPPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("Player Engine & External Player Changer") {
                settingsRow("Built-In Player Engine") {
                    Picker("Built-In Player Engine", selection: $store.settings.useTOSPlayerOnMac) {
                        Text("YouTube IFrame").tag(true)
                        Text("Google Player (Direct)").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityIdentifier("settings.useTOSPlayerOnMacToggle")
                }
                Text(
                    store.settings.useTOSPlayerOnMac
                        ? "Uses YouTube's official embedded player. Switch to Google Player (Direct) for ultra-fast (~300ms) ad-free playback with Google's clean HTML5 controls, HD quality selector, and 0ms offline video playback."
                        : "Uses SmartTube's fast Google HTML5 Direct Player: ~300ms startup, ad-free playback, crisp Google HTML5 bottom seek bar & ⋮ menu (Download, Speed, Quality, PiP, Open in Chrome), and instant offline MP4 playback."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()

                settingsRow("Default Player When Opening Videos") {
                    Picker("Default External Player", selection: $store.settings.macExternalPlayer) {
                        ForEach(AppSettings.MacExternalPlayer.allCases, id: \.self) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .frame(width: 240)
                    .accessibilityIdentifier("settings.macExternalPlayerPicker")
                }
                Text(
                    "Choose Built-in SmartTube Player, or automatically hand off clicked videos to IINA, VLC, mpv, or your Default Web Browser. You can also switch engines or open any video in an external player from the Watch Page toolbar or right-click menu."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            settingsCard("Audio, Language & Background Playback") {
                settingsRow("Preferred Audio Language") {
                    Picker("Preferred Audio Language", selection: $store.settings.preferredAudioLanguage) {
                        Text("System Default").tag(nil as String?)
                        Divider()
                        Text("English").tag("en" as String?)
                        Text("Spanish").tag("es" as String?)
                        Text("French").tag("fr" as String?)
                        Text("German").tag("de" as String?)
                        Text("Japanese").tag("ja" as String?)
                        Text("Korean").tag("ko" as String?)
                        Text("Portuguese (Brazil)").tag("pt-BR" as String?)
                        Text("Chinese (Simplified)").tag("zh-Hans" as String?)
                        Divider()
                        Text("Original Track Only").tag("original" as String?)
                    }
                    .frame(width: 220)
                    .accessibilityIdentifier("settings.preferredAudioLanguageRow")
                }

                settingsRow("Preferred Subtitle / Caption Language") {
                    Picker("Preferred Captions", selection: $store.settings.preferredCaptionLanguage) {
                        Text("Off").tag(nil as String?)
                        Divider()
                        Text("English").tag("en" as String?)
                        Text("Spanish").tag("es" as String?)
                        Text("French").tag("fr" as String?)
                        Text("German").tag("de" as String?)
                        Text("Japanese").tag("ja" as String?)
                        Text("Korean").tag("ko" as String?)
                        Text("Portuguese").tag("pt" as String?)
                        Text("Chinese").tag("zh" as String?)
                    }
                    .frame(width: 220)
                }

                Toggle("Audio-Only Mode (Direct Stream)", isOn: $store.settings.audioOnlyMode)
                Toggle("Background Playback", isOn: $store.settings.backgroundPlaybackEnabled)
            }

            settingsCard("Display Sleep While Playing") {
                Toggle(
                    "Keep Screen Awake While Playing Video",
                    isOn: $store.settings.preventDisplaySleepDuringPlayback
                )
                .onChange(of: store.settings.preventDisplaySleepDuringPlayback) { _, _ in
                    MacPlayerCoordinator.shared.syncSettings(store.settings)
                }
                Text(
                    "When enabled, macOS will not dim or turn off the display while a video is actively playing. Off by default so watching a video to fall asleep still lets the screen turn off naturally."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            settingsCard("Picture-in-Picture (PiP) & Movable Mini-Player") {
                Toggle("Enable Floating Picture-in-Picture (PiP) Window", isOn: $store.settings.pipEnabled)

                Text(
                    "Opens SmartTube's floating Always-on-Top PiP window: grab the top bar to move it anywhere across displays, drag any edge or the bottom-right corner to resize freely, or click S / M / L for quick sizes."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Toggle(
                    "Auto-Pop Into PiP When Leaving Watch Page",
                    isOn: $store.settings.autoPiPOnNavigateAway
                )
                .disabled(!store.settings.pipEnabled)

                Divider().padding(.vertical, 2)

                Toggle("Enable Movable In-Window Mini-Player", isOn: $store.settings.miniPlayerEnabled)

                settingsRow("Mini-Player Position") {
                    HStack(spacing: 8) {
                        let moved = abs(store.settings.miniPlayerOffsetX) > 2
                            || abs(store.settings.miniPlayerOffsetY) > 2
                        Text(moved ? "Custom Dragged Position" : "Default (Bottom-Right)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Reset to Bottom-Right") {
                            store.settings.miniPlayerOffsetX = 0
                            store.settings.miniPlayerOffsetY = 0
                        }
                        .controlSize(.small)
                        .disabled(!moved)
                    }
                }
                Text("Grab the Mini-Player's top handle bar or bottom strip to drag the compact card anywhere inside the window. Double-click the top handle to snap it back.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            settingsCard("Playback, Speeds, Video Fit & Stream Quality") {
                settingsRow("Default Playback Speed") {
                    Picker("Playback Speed", selection: $store.settings.playbackSpeed) {
                        ForEach(store.settings.effectiveAvailableSpeeds, id: \.self) { s in
                            Text(s == 1.0 ? "Normal (1×)" : String(format: "%.2g×", s)).tag(s)
                        }
                    }
                    .frame(width: 160)
                }
                Toggle("Enable Extended Morphe Speeds (up to 4.0×)", isOn: $store.settings.customPlaybackSpeedsEnabled)
                settingsRow("Default Quality") {
                    Picker("Default Quality", selection: $store.settings.preferredQuality) {
                        ForEach(AppSettings.VideoQuality.allCases, id: \.self) { q in
                            Text(q.rawValue.capitalized).tag(q)
                        }
                    }
                    .frame(width: 160)
                    .accessibilityIdentifier("settings.preferredQualityPicker")
                }
                settingsRow("Video Fit") {
                    Picker("Video Fit", selection: $store.settings.videoGravityMode) {
                        Text("Fit (Letterbox)").tag(AppSettings.VideoGravityMode.fit)
                        Text("Fill (Crop)").tag(AppSettings.VideoGravityMode.fill)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                settingsRow("Hide Controls After") {
                    Picker("Hide Controls After", selection: $store.settings.controlsHideTimeout) {
                        Text("2s").tag(2)
                        Text("3s").tag(3)
                        Text("4s").tag(4)
                        Text("5s").tag(5)
                        Text("8s").tag(8)
                        Text("10s").tag(10)
                    }
                    .frame(width: 120)
                }
                Stepper(
                    "Seek Backward Interval: \(store.settings.seekBackSeconds) s",
                    value: $store.settings.seekBackSeconds,
                    in: 5...60,
                    step: 5
                )
                .accessibilityIdentifier("settings.seekBackRow")
                Stepper(
                    "Seek Forward Interval: \(store.settings.seekForwardSeconds) s",
                    value: $store.settings.seekForwardSeconds,
                    in: 5...60,
                    step: 5
                )
                .accessibilityIdentifier("settings.seekForwardRow")
                Toggle("Autoplay Next Video", isOn: $store.settings.autoplayEnabled)
                Toggle("Loop Video", isOn: $store.settings.loopEnabled)
                Toggle("Shuffle Recommendations", isOn: $store.settings.shuffleEnabled)
                Toggle("Shuffle Current Queue", isOn: $store.settings.queueShuffleEnabled)
                Toggle("Prefer H.264 Hardware Codec", isOn: $store.settings.preferH264)
                    .accessibilityIdentifier("settings.preferH264Toggle")

                Divider()
                settingsRow("PO Token Service URL (Optional)") {
                    TextField("http://127.0.0.1:4416", text: $poTokenURLDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .onSubmit {
                            let trimmed = poTokenURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            store.settings.poTokenServiceURL = trimmed.isEmpty ? nil : URL(string: trimmed)
                        }
                }
            }
        }
    }
}
#endif
