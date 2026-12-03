// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import SmartTubeIOSCore
import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - DownloadsView

/// Shows videos that have been downloaded to the device via VideoDownloadService.
/// On macOS, provides a full Offline Media Library with live download progress, search,
/// Finder integration, MP4 export/import, and instant 0ms playback in the Google HTML5 Player.
struct DownloadsView: View {
    @Environment(DownloadStore.self) private var envDownloadStore: DownloadStore?
    private var downloadStore: DownloadStore { envDownloadStore ?? .shared }

    #if os(iOS)
    @Environment(PlayerStateStore.self) private var playerState
    #elseif os(macOS)
    @Environment(MacPlayerCoordinator.self) private var macCoordinator: MacPlayerCoordinator?
    @Environment(VideoDownloadService.self) private var envDownloadService: VideoDownloadService?
    private var downloadService: VideoDownloadService { envDownloadService ?? .shared }
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @State private var searchQuery: String = ""
    @State private var sortOrder: MacDownloadSort = .newest
    @State private var confirmClearAll: Bool = false
    #else
    @State private var selectedVideo: Video?
    #endif

    @State private var deleteConfirmationVideoId: String?

    #if os(macOS)
    enum MacDownloadSort: String, CaseIterable, Identifiable {
        case newest = "Newest"
        case title = "Title"
        case largest = "Largest"
        var id: String { rawValue }
    }
    #endif

    var body: some View {
        #if os(iOS)
        iOSBody
        #elseif os(macOS)
        macOSBody
        #else
        tvOSBody
        #endif
    }

    // MARK: - macOS Offline Library

    #if os(macOS)
    private var filteredEntries: [DownloadedVideo] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = downloadStore.entries.filter { entry in
            guard !q.isEmpty else { return true }
            return entry.title.lowercased().contains(q)
                || entry.channelTitle.lowercased().contains(q)
        }
        switch sortOrder {
        case .newest:
            return base.sorted { $0.downloadedAt > $1.downloadedAt }
        case .title:
            return base.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .largest:
            return base.sorted { fileBytes(for: $0) > fileBytes(for: $1) }
        }
    }

    private func fileBytes(for entry: DownloadedVideo) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.fileURL.path),
            let bytes = attrs[.size] as? Int64
        else { return 0 }
        return bytes
    }

    private var formattedTotalStorage: String {
        let total = downloadStore.totalDiskBytes
        if total <= 0 { return "0 MB" }
        let gb = Double(total) / 1_000_000_000
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(total) / 1_000_000
        return String(format: "%.1f MB", max(0.1, mb))
    }

    private var macOSBody: some View {
        VStack(spacing: 0) {
            macHeaderBar
            Divider().opacity(0.6)

            if downloadService.state.isActive {
                activeDownloadBanner
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
            }

            if downloadStore.entries.isEmpty && !downloadService.state.isActive {
                macEmptyState
            } else if filteredEntries.isEmpty && !searchQuery.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("No downloads matching \"\(searchQuery)\"")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredEntries) { entry in
                            MacDownloadedVideoCard(
                                entry: entry,
                                accentColor: store.settings.resolvedAccentColor,
                                cornerRadius: CGFloat(store.settings.cardCornerStyle.radius),
                                onPlay: {
                                    playOffline(entry)
                                },
                                onRevealInFinder: {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.fileURL])
                                },
                                onExportCopy: {
                                    exportCopy(entry)
                                },
                                onDelete: {
                                    deleteConfirmationVideoId = entry.videoId
                                }
                            )
                            .accessibilityIdentifier("downloads.videoRow.\(entry.videoId)")
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                }
            }
        }
        .alert(
            "Delete Offline Video?",
            isPresented: Binding(
                get: { deleteConfirmationVideoId != nil },
                set: { if !$0 { deleteConfirmationVideoId = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let vid = deleteConfirmationVideoId {
                    downloadStore.remove(videoId: vid)
                }
                deleteConfirmationVideoId = nil
            }
            Button("Cancel", role: .cancel) {
                deleteConfirmationVideoId = nil
            }
        } message: {
            Text("This removes the local MP4 file from your Mac. You can re-download it anytime.")
        }
        .alert("Clear All Downloads?", isPresented: $confirmClearAll) {
            Button("Delete All", role: .destructive) {
                downloadStore.removeAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All \(downloadStore.entries.count) downloaded MP4 files will be deleted from SmartTubeDownloads.")
        }
    }

    private var macHeaderBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text("Downloads")
                        .font(.title2.weight(.bold))
                    Text("\(downloadStore.entries.count) \(downloadStore.entries.count == 1 ? "video" : "videos") · \(formattedTotalStorage)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Text("Play downloaded MP4s offline with zero buffering in the Google HTML5 Player.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search downloads…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .frame(width: 150)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06), in: Capsule())

            Picker("Sort", selection: $sortOrder) {
                ForEach(MacDownloadSort.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 105)

            Button {
                importLocalMP4File()
            } label: {
                Label("Import MP4…", systemImage: "plus.rectangle.on.folder")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Import a local .mp4 video file into your Offline Library")

            Button {
                NSWorkspace.shared.open(downloadStore.downloadsFolderURL)
            } label: {
                Label("Open Folder", systemImage: "folder")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open ~/Documents/SmartTubeDownloads in Finder")

            if !downloadStore.entries.isEmpty {
                Button(role: .destructive) {
                    confirmClearAll = true
                } label: {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Clear all downloaded videos")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var activeDownloadBanner: some View {
        let progressVal: Double? = {
            switch downloadService.state {
            case .downloading(let p): return max(0.02, min(1.0, p))
            case .saving: return 0.98
            default: return nil
            }
        }()
        let statusLabel: String = {
            switch downloadService.state {
            case .fetching: return "Resolving highest-quality MP4 stream…"
            case .downloading(let p): return "Downloading HD stream — \(Int((p * 100).rounded()))%"
            case .saving: return "Finalizing lossless MP4 container…"
            default: return "Downloading…"
            }
        }()

        return HStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(store.settings.resolvedAccentColor)

            VStack(alignment: .leading, spacing: 6) {
                Text(downloadService.activeVideoTitle ?? "Downloading Video…")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let progressVal {
                    ProgressView(value: progressVal, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(store.settings.resolvedAccentColor)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
                Text(statusLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 10)

            Button("Cancel") {
                downloadService.reset()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(
            store.settings.resolvedAccentColor.opacity(0.09),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(store.settings.resolvedAccentColor.opacity(0.25), lineWidth: 1)
        )
    }

    private var macEmptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(store.settings.resolvedAccentColor.opacity(0.12))
                    .frame(width: 84, height: 84)
                Image(systemName: "arrow.down.to.line.circle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(store.settings.resolvedAccentColor)
            }
            Text("No Offline Videos Yet")
                .font(.title3.weight(.bold))
            Text("Click the **Download** button on any Watch Page, right-click any video card, or use the **⋮ → Download** menu inside the Google Player to save videos for offline playback.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)

            HStack(spacing: 10) {
                Button {
                    importLocalMP4File()
                } label: {
                    Label("Import Local MP4…", systemImage: "plus.rectangle.on.folder")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    NSWorkspace.shared.open(downloadStore.downloadsFolderURL)
                } label: {
                    Label("Open Downloads Folder", systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads.emptyState")
    }

    private func playOffline(_ entry: DownloadedVideo) {
        (macCoordinator ?? MacPlayerCoordinator.shared).open(
            video: entry.video,
            api: api,
            settings: store.settings,
            authToken: auth.accessToken,
            sapisid: auth.sapisid,
            forceBuiltIn: true
        )
    }

    private func exportCopy(_ entry: DownloadedVideo) {
        let panel = NSSavePanel()
        let cleanTitle = entry.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: " -")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(cleanTitle.isEmpty ? entry.videoId : cleanTitle).mp4"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let dest = panel.url {
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: entry.fileURL, to: dest)
        }
    }

    private func importLocalMP4File() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Import to Downloads"
        guard panel.runModal() == .OK else { return }

        for srcURL in panel.urls {
            let baseName = srcURL.deletingPathExtension().lastPathComponent
            let syntheticID = "local-" + UUID().uuidString.prefix(8).lowercased()
            let destURL = downloadStore.destinationURL(for: syntheticID)
            try? FileManager.default.createDirectory(
                at: destURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: destURL)
            if (try? FileManager.default.copyItem(at: srcURL, to: destURL)) != nil {
                downloadStore.add(
                    DownloadedVideo(
                        videoId: syntheticID,
                        title: baseName,
                        channelTitle: "Imported Local Video",
                        thumbnailURL: nil,
                        duration: 0,
                        fileURL: destURL,
                        downloadedAt: Date()
                    )
                )
            }
        }
    }
    #endif

    // MARK: - iOS & tvOS

    #if os(iOS)
    private var iOSBody: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Downloads")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 12)

            if downloadStore.entries.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(downloadStore.entries.sorted { $0.downloadedAt > $1.downloadedAt }) { entry in
                        DownloadedVideoRow(entry: entry)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                playerState.play(video: entry.video)
                            }
                            .accessibilityIdentifier("downloads.videoRow.\(entry.videoId)")
                    }
                    .onDelete { indexSet in
                        let sorted = downloadStore.entries.sorted { $0.downloadedAt > $1.downloadedAt }
                        for idx in indexSet {
                            deleteConfirmationVideoId = sorted[idx].videoId
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .alert(
            "Delete Download",
            isPresented: Binding(
                get: { deleteConfirmationVideoId != nil },
                set: { if !$0 { deleteConfirmationVideoId = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let vid = deleteConfirmationVideoId {
                    downloadStore.remove(videoId: vid)
                }
                deleteConfirmationVideoId = nil
            }
            Button("Cancel", role: .cancel) {
                deleteConfirmationVideoId = nil
            }
        } message: {
            Text("This video will be removed from your device. You can re-download it from the player.")
        }
    }
    #else
    private var tvOSBody: some View {
        emptyState
    }
    #endif

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.down.to.line.circle")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("No Downloaded Videos")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Download a video from the player to watch it offline.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads.emptyState")
    }
}

// MARK: - macOS Downloaded Video Card

#if os(macOS)
private struct MacDownloadedVideoCard: View {
    let entry: DownloadedVideo
    let accentColor: Color
    let cornerRadius: CGFloat
    let onPlay: () -> Void
    let onRevealInFinder: () -> Void
    let onExportCopy: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private var fileSizeDescription: String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.fileURL.path),
            let bytes = attrs[.size] as? Int64
        else { return "" }
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / 1_000_000
        return String(format: "%.1f MB", max(0.1, mb))
    }

    private var durationDescription: String {
        guard entry.duration > 0 else { return "" }
        let total = Int(entry.duration)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: entry.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    default:
                        ZStack {
                            Color.black.opacity(0.85)
                            Image(systemName: "film.fill")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
                .frame(width: 176, height: 99)
                .clipShape(RoundedRectangle(cornerRadius: max(6, cornerRadius * 0.7), style: .continuous))

                if isHovered {
                    RoundedRectangle(cornerRadius: max(6, cornerRadius * 0.7), style: .continuous)
                        .fill(.black.opacity(0.42))
                        .frame(width: 176, height: 99)
                        .overlay {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(.white)
                                .shadow(radius: 4)
                        }
                }

                if !durationDescription.isEmpty {
                    Text(durationDescription)
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                }
            }
            .onTapGesture(perform: onPlay)

            VStack(alignment: .leading, spacing: 6) {
                Text(entry.title)
                    .font(.headline)
                    .lineLimit(2)

                Text(entry.channelTitle.isEmpty ? "Downloaded Video" : entry.channelTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Label("Offline MP4", systemImage: "checkmark.seal.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accentColor.opacity(0.12), in: Capsule())

                    if !fileSizeDescription.isEmpty {
                        Text(fileSizeDescription)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text("Saved \(Self.dateFormatter.string(from: entry.downloadedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)

            HStack(spacing: 8) {
                Button(action: onPlay) {
                    Label("Play Offline", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(action: onRevealInFinder) {
                    Image(systemName: "folder")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Show MP4 in Finder")

                Button(action: onExportCopy) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Save MP4 Copy As…")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Delete Offline Video")
            }
        }
        .padding(12)
        .background(
            Color.primary.opacity(isHovered ? 0.065 : 0.035),
            in: RoundedRectangle(cornerRadius: max(8, cornerRadius), style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: max(8, cornerRadius), style: .continuous)
                .strokeBorder(Color.primary.opacity(isHovered ? 0.14 : 0.06), lineWidth: 1)
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            Button {
                onPlay()
            } label: {
                Label("Play Offline in Google Player", systemImage: "play.fill")
            }
            Button {
                onRevealInFinder()
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            Button {
                onExportCopy()
            } label: {
                Label("Save MP4 Copy As…", systemImage: "square.and.arrow.down")
            }
            Divider()
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete Offline Download", systemImage: "trash")
            }
        }
    }
}
#endif

// MARK: - iOS DownloadedVideoRow

#if os(iOS)
private struct DownloadedVideoRow: View {
    let entry: DownloadedVideo

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    private var fileSizeDescription: String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.fileURL.path),
            let bytes = attrs[.size] as? Int64
        else { return "" }
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(bytes) / 1_000_000
        return String(format: "%.0f MB", mb)
    }

    private var durationDescription: String {
        guard entry.duration > 0 else { return "" }
        let mins = Int(entry.duration) / 60
        let secs = Int(entry.duration) % 60
        return String(format: "%d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.thumbnailURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Rectangle().foregroundStyle(.secondary.opacity(0.3))
                }
            }
            .frame(width: 100, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.subheadline)
                    .lineLimit(2)
                Text(entry.channelTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if !durationDescription.isEmpty {
                        Text(durationDescription)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !fileSizeDescription.isEmpty {
                        Text(fileSizeDescription)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(Self.dateFormatter.string(from: entry.downloadedAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
#endif
#endif  // ENABLE_DOWNLOADS
