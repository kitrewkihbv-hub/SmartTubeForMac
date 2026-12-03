#if os(macOS)
import AppKit
import AVKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacWatchView

/// Full YouTube-style desktop Watch Page for macOS with customizable Theater Mode,
/// Ambient Cinema Glow, PiP, Mini-Player, Action Bar, Description, Comments, and Chat/Up-Next side panel.
struct MacWatchView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    let onOpenChannel: (String) -> Void
    let onMinimizeToBrowse: () -> Void

    @Environment(SettingsStore.self) var store
    @Environment(AuthService.self) var auth
    @Environment(\.innerTubeAPI) var api
    @Environment(\.colorScheme) var colorScheme
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var envDownloadService: VideoDownloadService?
    var downloadService: VideoDownloadService { envDownloadService ?? .shared }
    #endif

    @State var isDescriptionExpanded = false
    @State var selectedRightTab: AppSettings.WatchRightPanelTab = .upNext
    @State var isChannelFollowed = false
    @State var playlistPickerMode: PlaylistPickerSheet.Mode?
    @State var statusBannerText: String?
    @State var commentsSearchQuery: String = ""
    @State var commentsTimedOnly: Bool = false
    @State private var showCinemaTopOverlay = false

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 960
            let showSidePanel = !store.settings.zenModeEnabled
                && (store.settings.showRelatedVideosPanel || store.settings.showLiveChatPanel)
            if coordinator.isTheaterMode || !isWide {
                theaterOrCompactLayout(
                    viewportSize: geo.size,
                    showSidePanel: showSidePanel,
                    isWide: isWide
                )
            } else {
                standardTwoColumnLayout(viewportSize: geo.size, showSidePanel: showSidePanel)
            }
        }
        .macPageCanvasBackground(store.settings, colorScheme: colorScheme)
        .environment(
            \.openURL,
            OpenURLAction { url in
                if url.scheme == "smarttube", url.host == "seek",
                    let sec = Double(url.lastPathComponent)
                {
                    coordinator.seek(to: sec)
                    return .handled
                }
                return .systemAction
            }
        )
        .onAppear {
            isDescriptionExpanded = store.settings.autoExpandDescription
            selectedRightTab = store.settings.defaultRightPanelTab
        }
        .onChange(of: coordinator.currentVideo?.id) { _, _ in
            isDescriptionExpanded = store.settings.autoExpandDescription
        }
        .onChange(of: coordinator.tosVM?.playerState) { _, _ in
            MacNowPlayingManager.shared.publishNowPlaying(force: true)
        }
        .onChange(of: coordinator.tosVM?.playerError) { _, err in
            if let err, err.isFatal {
                coordinator.fallbackToStandardEngineIfNeeded()
            }
        }
        .task(id: coordinator.displayChannelId) {
            if let channelId = coordinator.displayChannelId, !channelId.isEmpty {
                isChannelFollowed = await LocalSubscriptionStore.shared.isFollowing(channelId)
            } else {
                isChannelFollowed = false
            }
        }
        .sheet(item: $playlistPickerMode) { mode in
            if let video = coordinator.currentVideo {
                PlaylistPickerSheet(
                    mode: mode,
                    video: video,
                    sourcePlaylistId: video.playlistId,
                    api: api
                ) { result in
                    if case .success(let info) = result {
                        flashBanner("Saved to \(info.title)")
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let statusBannerText {
                Text(statusBannerText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onExitCommand {
            if coordinator.isFullWindowCinema {
                coordinator.exitTrueFullscreen()
            } else if coordinator.isTheaterMode {
                coordinator.isTheaterMode = false
            } else {
                onMinimizeToBrowse()
            }
        }
    }

    // MARK: - Layouts

    private func standardTwoColumnLayout(viewportSize: CGSize, showSidePanel: Bool) -> some View {
        let rightWidth: CGFloat = showSidePanel ? min(410, max(340, viewportSize.width * 0.31)) : 0
        return HStack(alignment: .top, spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    videoPlayerStage(cornerRadius: store.settings.resolvedCornerRadius)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    watchPrimaryMetadataSection
                    descriptionAndChaptersCard
                    if store.settings.showCommentsSection && !store.settings.zenModeEnabled {
                        commentsCard
                    }
                }
                .padding(.leading, 22)
                .padding(.trailing, showSidePanel ? 4 : 22)
                .padding(.vertical, 18)
            }

            if showSidePanel {
                MacWatchRightPanelView(
                    coordinator: coordinator,
                    selectedTab: $selectedRightTab
                )
                .frame(width: rightWidth)
                .padding(.trailing, 20)
                .padding(.vertical, 18)
            }
        }
    }

    private func theaterOrCompactLayout(
        viewportSize: CGSize,
        showSidePanel: Bool,
        isWide: Bool
    ) -> some View {
        // Compute exact 16:9 stage dimensions BEFORE passing to WKWebView / AVPlayerLayer:
        // Previously `.aspectRatio(16/9, contentMode: .fit)` followed by `.frame(maxHeight: ...)`
        // left the underlying NSView taller than the clamped layout frame so it overflowed ("no-clipped")
        // over the video title & channel bar below!
        let horizontalInset: CGFloat = coordinator.isTheaterMode ? 0 : 20
        let availableStageWidth = max(320, viewportSize.width - horizontalInset * 2)
        let maxStageHeight = max(280, viewportSize.height * 0.66)
        let stageHeight = min(availableStageWidth * 9.0 / 16.0, maxStageHeight)
        let stageWidth = min(availableStageWidth, stageHeight * 16.0 / 9.0)
        let stageRadius = coordinator.isTheaterMode ? 0 : store.settings.resolvedCornerRadius

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZStack {
                    if coordinator.isTheaterMode {
                        Color.black
                    }
                    videoPlayerStage(cornerRadius: stageRadius)
                        .frame(width: stageWidth, height: stageHeight)
                }
                .frame(maxWidth: .infinity)
                .frame(height: stageHeight)
                .padding(.horizontal, horizontalInset)
                .padding(.top, coordinator.isTheaterMode ? 0 : 14)

                if isWide && showSidePanel {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 16) {
                            watchPrimaryMetadataSection
                            descriptionAndChaptersCard
                            if store.settings.showCommentsSection && !store.settings.zenModeEnabled {
                                commentsCard
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        MacWatchRightPanelView(
                            coordinator: coordinator,
                            selectedTab: $selectedRightTab
                        )
                        .frame(width: 390, height: 680)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 24)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        watchPrimaryMetadataSection
                        descriptionAndChaptersCard
                        if showSidePanel {
                            MacWatchRightPanelView(
                                coordinator: coordinator,
                                selectedTab: $selectedRightTab
                            )
                            .frame(height: 520)
                        }
                        if store.settings.showCommentsSection && !store.settings.zenModeEnabled {
                            commentsCard
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private var fullWindowCinemaBody: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            videoPlayerStage(cornerRadius: 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            // Auto-hiding top-right corner hover zone: completely invisible while watching;
            // only reveals PiP & Exit Fullscreen when moving cursor into the top-right corner.
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: 260, height: 56)
                    .contentShape(Rectangle())

                if showCinemaTopOverlay {
                    HStack(spacing: 8) {
                        Button {
                            coordinator.togglePiP()
                        } label: {
                            Label("PiP", systemImage: coordinator.isPiPActive ? "pip.exit" : "pip.enter")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.black.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.exitTrueFullscreen()
                        } label: {
                            Label("Exit Fullscreen", systemImage: "arrow.down.right.and.arrow.up.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.black.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 14)
                    .padding(.trailing, 18)
                    .transition(.opacity)
                }
            }
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.15)) {
                    showCinemaTopOverlay = hovering
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Player Stage + Ambient Cinema Glow

    @ViewBuilder
    private func videoPlayerStage(cornerRadius: CGFloat) -> some View {
        let ambientThumb = coordinator.currentVideo?.highQualityThumbnailURL
            ?? coordinator.currentVideo?.thumbnailURL
        let showAmbient = store.settings.ambientModeEnabled
            && !coordinator.isFullWindowCinema
            && !coordinator.isTheaterMode
        let pageSurfaceColor = store.settings.surfaceBackground(for: colorScheme)
            ?? Color(nsColor: .windowBackgroundColor)

        ZStack {
            Color.black

            if coordinator.isFullWindowCinema {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 36))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("Playing in Full Screen")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button("Exit Full Screen") {
                        coordinator.exitTrueFullscreen()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if coordinator.isPiPActive {
                VStack(spacing: 12) {
                    Image(systemName: "pip.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(.white.opacity(0.8))
                    Text("Playing in Picture-in-Picture")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button("Bring Video Back Here") {
                        coordinator.togglePiP()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if coordinator.isUsingTOSPlayer, let tosVM = coordinator.tosVM {
                YouTubeWebPlayerView(
                    webView: tosVM.webView,
                    reattachToken: coordinator.webViewReattachToken,
                    onWindowReady: { [weak tosVM] in
                        tosVM?.startIfNeededWhenWindowReady()
                    }
                )
                .id(tosVM.videoId)
                if !tosVM.isReady && tosVM.playerError == nil {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .allowsHitTesting(false)
                }
                if let seg = tosVM.currentToastSegment {
                    sponsorToastButton(
                        title: "Skip \(seg.category.displayName)",
                        icon: "forward.fill"
                    ) {
                        tosVM.seekTo(seg.end)
                        tosVM.currentToastSegment = nil
                    }
                }
                if let autoSeg = tosVM.recentAutoSkip {
                    sponsorToastButton(
                        title: "Skipped \(autoSeg.category.displayName) — Undo",
                        icon: "arrow.uturn.backward"
                    ) {
                        tosVM.undoAutoSkip()
                    }
                }
            } else if let googleVM = coordinator.googleVM {
                MacGooglePlayerView(
                    vm: googleVM,
                    videoGravity: store.settings.videoGravityMode.avGravity,
                    isFullscreen: coordinator.isFullWindowCinema,
                    onLayerReady: { layer in
                        coordinator.attachAVPlayerLayer(layer)
                    }
                )
                .id("google-\(googleVM.videoId)")
                if let seg = googleVM.currentToastSegment {
                    sponsorToastButton(
                        title: "Skip \(seg.category.displayName)",
                        icon: "forward.fill"
                    ) {
                        googleVM.seek(to: seg.end)
                        googleVM.currentToastSegment = nil
                    }
                }
                if let autoSeg = googleVM.recentAutoSkip {
                    sponsorToastButton(
                        title: "Skipped \(autoSeg.category.displayName) — Undo",
                        icon: "arrow.uturn.backward"
                    ) {
                        googleVM.undoAutoSkip()
                    }
                }
            } else if let avVM = coordinator.avVM {
                PlayerNSLayerView(
                    player: avVM.player,
                    videoGravity: store.settings.videoGravityMode.avGravity,
                    onLayerReady: { layer in
                        coordinator.attachAVPlayerLayer(layer)
                    }
                )
                if avVM.isLoading {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .allowsHitTesting(false)
                }
                if let seg = avVM.currentToastSegment {
                    sponsorToastButton(
                        title: "Skip \(seg.category.displayName)",
                        icon: "forward.fill"
                    ) {
                        avVM.seek(to: seg.end)
                    }
                }
            }

            if cornerRadius > 0
                && !coordinator.isFullWindowCinema
                && !coordinator.isTheaterMode
                && !store.settings.hasActiveMacBackground
            {
                PlayerCornerBezelShape(cornerRadius: cornerRadius)
                    .fill(pageSurfaceColor, style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
            }
        }
        // IMPORTANT: Do NOT wrap WKWebView / AVPlayerLayer in SwiftUI .clipShape(...)!
        // Offscreen alpha-masking on macOS WindowServer blanks WebKit's cross-process
        // GPU <video> IOSurface plane to solid black in Fullscreen and PiP.
        .background {
            ZStack {
                if cornerRadius > 0 {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.black)
                        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
                }
                if showAmbient, let thumb = ambientThumb {
                    GeometryReader { geo in
                        AsyncImage(url: thumb) { phase in
                            if case .success(let img) = phase {
                                img.resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .blur(radius: 44)
                                    .opacity(colorScheme == .dark ? 0.45 : 0.22)
                            }
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(cornerRadius > 0 ? 0.12 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onChange(of: coordinator.tosVM?.playerError) { _, error in
            if let error, error.isFatal {
                coordinator.fallbackToStandardEngineIfNeeded()
            }
        }
    }

    private func sponsorToastButton(
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button(action: action) {
                    Label(title, systemImage: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.trailing, 18)
            .padding(.bottom, 54)
        }
    }

    // MARK: - Title, Channel & Action Bar

    private var watchPrimaryMetadataSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(coordinator.displayTitle)
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            HStack(alignment: .center, spacing: 12) {
                Button {
                    if let cid = coordinator.displayChannelId, !cid.isEmpty {
                        onOpenChannel(cid)
                    }
                } label: {
                    let chName = coordinator.displayChannelTitle.isEmpty
                        ? "YouTube Channel"
                        : coordinator.displayChannelTitle
                    HStack(spacing: 10) {
                        ChannelAvatarView(
                            channelId: coordinator.displayChannelId,
                            channelTitle: chName,
                            avatarURL: coordinator.watchDetails?.channelAvatarURL ?? coordinator.currentVideo?.channelAvatarURL,
                            size: 40
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(chName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let subs = coordinator.watchDetails?.subscriberCountText, !subs.isEmpty {
                                Text(subs)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let cid = coordinator.displayChannelId, !cid.isEmpty {
                    Button {
                        toggleFollowChannel(id: cid)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isChannelFollowed ? "bell.fill" : "plus")
                                .font(.caption.weight(.bold))
                            Text(isChannelFollowed ? "Following" : "Subscribe")
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            isChannelFollowed
                                ? Color.primary.opacity(0.10)
                                : (colorScheme == .dark ? Color.white : Color.black),
                            in: Capsule()
                        )
                        .foregroundStyle(
                            isChannelFollowed
                                ? Color.primary
                                : (colorScheme == .dark ? Color.black : Color.white)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 8)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    likeDislikeSegmentedPill
                    playerChangerPill
                    speedSelectorPill
                    transportPills
                    if store.settings.pipEnabled {
                        actionPillButton(
                            title: coordinator.isPiPActive ? "Exit PiP" : "PiP",
                            icon: coordinator.isPiPActive ? "pip.exit" : "pip.enter",
                            isActive: coordinator.isPiPActive
                        ) {
                            coordinator.togglePiP()
                        }
                    }
                    if store.settings.miniPlayerEnabled {
                        actionPillButton(title: "Mini", icon: "rectangle.bottomhalf.inset.filled") {
                            onMinimizeToBrowse()
                        }
                    }
                    actionPillButton(
                        title: "Theater",
                        icon: "rectangle.inset.filled",
                        isActive: coordinator.isTheaterMode
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            coordinator.isTheaterMode.toggle()
                        }
                    }
                    actionPillButton(
                        title: "Fullscreen",
                        icon: "arrow.up.left.and.arrow.down.right"
                    ) {
                        coordinator.toggleTrueFullscreen()
                    }
                    #if ENABLE_DOWNLOADS
                    downloadActionPill
                    #endif
                    saveMenuPill
                    shareMenuPill
                    moreOptionsMenuPill
                }
                .padding(.vertical, 2)
            }
        }
    }
}
#endif
