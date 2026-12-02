#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MacSettingsPaneContent (SponsorBlock, DeArrow, Privacy, Backup & About)

extension MacSettingsPaneContent {

    var sponsorBlockPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("SponsorBlock Segment Skipping") {
                Toggle("Enable SponsorBlock", isOn: $store.settings.sponsorBlockEnabled)
                    .accessibilityIdentifier("settings.sponsorBlockToggle")

                if store.settings.sponsorBlockEnabled {
                    Divider()
                    ForEach(SponsorSegment.Category.allCases, id: \.self) { cat in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(cat.color)
                                .frame(width: 10, height: 10)
                            Text(cat.displayName)
                                .font(.subheadline)
                            Spacer()
                            Picker(
                                cat.displayName,
                                selection: Binding(
                                    get: { store.settings.sponsorBlockActions[cat] ?? .nothing },
                                    set: { store.settings.sponsorBlockActions[cat] = $0 }
                                )
                            ) {
                                Text("Auto-Skip").tag(AppSettings.SponsorBlockAction.skip)
                                Text("Show Skip Button").tag(AppSettings.SponsorBlockAction.showToast)
                                Text("Do Nothing").tag(AppSettings.SponsorBlockAction.nothing)
                            }
                            .labelsHidden()
                            .frame(width: 165)
                            .accessibilityIdentifier("settings.sponsorBlock.\(cat.rawValue)")
                        }
                    }
                    Divider()
                    settingsRow("Minimum Segment Length") {
                        Picker("Min. Segment Length", selection: $store.settings.sponsorBlockMinSegmentDuration) {
                            Text("Off").tag(0.0)
                            Text("1s").tag(1.0)
                            Text("2s").tag(2.0)
                            Text("5s").tag(5.0)
                            Text("10s").tag(10.0)
                        }
                        .frame(width: 120)
                    }
                }
            }

            if !store.settings.sponsorBlockExcludedChannels.isEmpty {
                settingsCard("Whitelisted Channels (\(store.settings.sponsorBlockExcludedChannels.count))") {
                    ForEach(
                        store.settings.sponsorBlockExcludedChannels.sorted(by: { $0.value < $1.value }),
                        id: \.key
                    ) { channelId, channelTitle in
                        HStack {
                            Text(channelTitle.isEmpty ? channelId : channelTitle)
                                .font(.subheadline)
                            Spacer()
                            Button("Remove") {
                                store.settings.sponsorBlockExcludedChannels.removeValue(forKey: channelId)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    var deArrowPane: some View {
        @Bindable var store = store
        return settingsCard("DeArrow Anti-Clickbait") {
            Toggle("Enable DeArrow Titles & Thumbnails", isOn: $store.settings.deArrowEnabled)
            Text(
                "Replaces sensationalist all-caps titles and clickbait thumbnails "
                    + "with accurate community-curated titles and real video frames."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    var privacyAndSyncPane: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("Watch History & iCloud Sync") {
                settingsRow("Watch History Recording") {
                    Picker("Watch History", selection: $store.settings.historyState) {
                        Text("Enabled").tag(AppSettings.HistoryState.enabled)
                        Text("Paused").tag(AppSettings.HistoryState.disabled)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                Toggle("Sync Subscriptions, Queue & History via iCloud", isOn: $store.settings.iCloudSyncEnabled)
                    .accessibilityIdentifier("settings.iCloudSyncToggle")
                if !LocalWatchHistoryStore.shared.entries.isEmpty {
                    Button("Clear Local Watch History", role: .destructive) {
                        LocalWatchHistoryStore.shared.clear()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("settings.clearLocalHistoryButton")
                }
            }

            settingsCard("Parental Controls & Settings PIN") {
                HStack(spacing: 10) {
                    if store.settings.settingsPINHash == nil {
                        Button("Set Settings Lock PIN") { parentalControlsSheetMode = .set }
                            .buttonStyle(.borderedProminent)
                            .tint(store.settings.resolvedAccentColor)
                            .accessibilityIdentifier("settings.setPINButton")
                    } else {
                        Button("Change PIN") { parentalControlsSheetMode = .change }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("settings.changePINButton")
                        Button("Remove PIN", role: .destructive) { parentalControlsSheetMode = .remove }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("settings.removePINButton")
                    }
                }
            }
        }
    }

    var backupAndResetPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard("Morphe JSON Configuration Export / Import") {
                Text(
                    "Export your entire Morphe theme, hex color, feed de-clutter, and "
                        + "SponsorBlock configuration to a portable JSON file, or import an existing setup."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button {
                        exportSettingsJSON()
                    } label: {
                        Label("Export Morphe Config (.json)", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.settings.resolvedAccentColor)

                    Button {
                        importSettingsJSON()
                    } label: {
                        Label("Import Morphe Config (.json)", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                }
                if let backupStatusMessage {
                    Text(backupStatusMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(store.settings.resolvedAccentColor)
                }
            }

            settingsCard("Reset") {
                Button("Reset All Settings to Factory Defaults", role: .destructive) {
                    store.reset()
                    hexDraft = store.settings.customAccentHex
                    backupStatusMessage = "Settings restored to defaults."
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("settings.resetAllButton")
            }
        }
    }

    var aboutPane: some View {
        @Bindable var store = store
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return VStack(alignment: .leading, spacing: 16) {
            settingsCard("Desktop Keyboard Shortcuts") {
                shortcutRow("⌘ K", "Focus Global Top Search Bar from anywhere")
                shortcutRow("⌘ ,", "Open Morphe Settings Window")
                shortcutRow("Esc", "Exit Full-Window Cinema or Theater Mode")
            }

            settingsCard("SmartTube for macOS") {
                settingsRow("Version") {
                    Text("\(v) (\(b))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Toggle("Disable Crash & Diagnostics Reporting", isOn: $store.settings.disableAnalytics)
                    .accessibilityIdentifier("settings.disableAnalyticsToggle")
                HStack(spacing: 12) {
                    if let url = URL(string: "https://github.com/milika/SmartTubeIOS") {
                        Link(destination: url) {
                            Label("View Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    Button {
                        CrashlyticsLogger.sendDiagnosticReport()
                        reportSent = true
                    } label: {
                        Label(reportSent ? "Diagnostic Sent" : "Send Diagnostic Report", systemImage: "ladybug")
                    }
                    .disabled(reportSent || store.settings.disableAnalytics)
                    .accessibilityIdentifier("settings.sendDiagnosticReportButton")
                }
            }
        }
    }

    func settingsCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            store.settings.elevatedCardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    func settingsRow<Control: View>(
        _ label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 20)
            control()
                .labelsHidden()
        }
        .frame(maxWidth: .infinity)
    }

    func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack {
            Text(desc)
                .font(.subheadline)
            Spacer()
            Text(keys)
                .font(.caption.monospaced().weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    func surfacePreviewColor(_ style: AppSettings.SurfaceStyle) -> Color {
        switch style {
        case .defaultSurface: return Color(red: 0.14, green: 0.14, blue: 0.16)
        case .oledBlack: return .black
        case .midnightBlue: return Color(red: 0.05, green: 0.07, blue: 0.13)
        case .warmCharcoal: return Color(red: 0.09, green: 0.08, blue: 0.07)
        case .amethystDark: return Color(red: 0.08, green: 0.05, blue: 0.14)
        case .crimsonObsidian: return Color(red: 0.10, green: 0.04, blue: 0.05)
        }
    }

    func exportSettingsJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SmartTube-Morphe-Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(store.settings) {
            try? data.write(to: url)
            backupStatusMessage = "Exported configuration to \(url.lastPathComponent)"
        }
    }

    func importSettingsJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
            let data = try? Data(contentsOf: url),
            let imported = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            backupStatusMessage = "Could not parse selected JSON file."
            return
        }
        store.settings = imported
        hexDraft = imported.customAccentHex
        backupStatusMessage = "Imported Morphe configuration from \(url.lastPathComponent)"
    }
}
#endif
