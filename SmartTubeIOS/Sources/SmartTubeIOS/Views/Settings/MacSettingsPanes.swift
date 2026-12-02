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
                LabeledContent("Color Mode") {
                    Picker("Color Mode", selection: $store.settings.themeName) {
                        ForEach(AppSettings.ThemeName.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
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
                    LabeledContent("Standard Accent Preset") {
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
                    LabeledContent("Fixed Desktop Video Grid Columns") {
                        Picker("Grid Columns", selection: $store.settings.macGridColumns) {
                            ForEach(AppSettings.availableMacGridColumnCounts, id: \.self) { count in
                                Text("\(count) Columns").tag(count)
                            }
                        }
                        .frame(width: 190)
                    }
                }
                Toggle("Smooth Card Hover Elevation", isOn: $store.settings.cardHoverEffectsEnabled)
                LabeledContent("Card Corner Style") {
                    Picker("Card Corner Style", selection: $store.settings.cardCornerStyle) {
                        ForEach(AppSettings.CardCornerStyle.allCases, id: \.self) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                LabeledContent("UI Spacing Density") {
                    Picker("UI Density", selection: $store.settings.uiDensity) {
                        ForEach(AppSettings.UIDensity.allCases, id: \.self) { d in
                            Text(d.displayName).tag(d)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                Toggle("High-Resolution 1080p Thumbnails", isOn: $store.settings.highResThumbnails)
                Toggle("Compact List Thumbnails", isOn: $store.settings.compactThumbnails)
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
                LabeledContent("Default Right-Side Panel Tab") {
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
            settingsCard("Picture-in-Picture (PiP) & Multitasking") {
                Toggle("Enable Floating Picture-in-Picture (PiP) Window", isOn: $store.settings.pipEnabled)
                Toggle(
                    "Auto-Pop Into PiP When Leaving Watch Page",
                    isOn: $store.settings.autoPiPOnNavigateAway
                )
                .disabled(!store.settings.pipEnabled)
                Toggle("Enable Docked Bottom-Right Mini-Player", isOn: $store.settings.miniPlayerEnabled)
            }

            settingsCard("Playback, Speeds & Stream Quality") {
                LabeledContent("Default Playback Speed") {
                    Picker("Playback Speed", selection: $store.settings.playbackSpeed) {
                        ForEach(store.settings.effectiveAvailableSpeeds, id: \.self) { s in
                            Text(s == 1.0 ? "Normal (1×)" : String(format: "%.2g×", s)).tag(s)
                        }
                    }
                    .frame(width: 160)
                }
                Toggle("Enable Extended Morphe Speeds (up to 4.0×)", isOn: $store.settings.customPlaybackSpeedsEnabled)
                LabeledContent("Preferred Quality") {
                    Picker("Default Quality", selection: $store.settings.preferredQuality) {
                        ForEach(AppSettings.VideoQuality.allCases, id: \.self) { q in
                            Text(q.rawValue.capitalized).tag(q)
                        }
                    }
                    .frame(width: 160)
                    .accessibilityIdentifier("settings.preferredQualityPicker")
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
                Toggle("Loop Active Video", isOn: $store.settings.loopEnabled)
                Toggle("Shuffle Up Next / Queue", isOn: $store.settings.shuffleEnabled)
                Toggle("Prefer H.264 Hardware Codec", isOn: $store.settings.preferH264)
                    .accessibilityIdentifier("settings.preferH264Toggle")
            }

            settingsCard("Player Engine") {
                Toggle("YouTube Official Embed Engine (Recommended)", isOn: $store.settings.useTOSPlayerOnMac)
                    .accessibilityIdentifier("settings.useTOSPlayerOnMacToggle")
                Text("Switch off to use Direct Stream (AVPlayer) with manual resolution selection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
#endif
