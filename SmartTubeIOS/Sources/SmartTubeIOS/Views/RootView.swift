import OSLog
import SmartTubeIOSCore
import SwiftUI

private let rootLog = Logger(subsystem: "com.void.smarttube.app", category: "RootView")

// MARK: - RootView
//
// Entry point that decides whether to show the main tab UI or the
// sign-in screen.  On macOS it uses a sidebar-based navigation.

public struct RootView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    /// Shared download service — observed here so the completion alert is shown
    /// at a stable level unaffected by context menu dismiss animations on cards.
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var envCardDownloadService: VideoDownloadService?
    private var cardDownloadService: VideoDownloadService { envCardDownloadService ?? .shared }
    #endif
    @State private var cardDownloadAlertItem: DownloadAlertItem?
    @State private var isLandscapeLayout = false

    public init() {}

    public var body: some View {
        @Bindable var browseVM = browseVM
        // Explicitly read cardDownloadService.state in body so SwiftUI's
        // @Observable tracking engine registers this view as a subscriber.
        // Without this, onChange(of: cardDownloadService.state) may not fire
        // when the state changes on an environment-injected @Observable object.
        #if ENABLE_DOWNLOADS
        let _ = cardDownloadService.state
        #endif
        Group {
            #if os(tvOS)
            MainTVTabView()
            #elseif os(macOS)
            MainSidebarView()
            #else
            MainTabView()
            #endif
        }
        .environment(\.isLandscapeLayout, isLandscapeLayout)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscapeLayout = $0 }
        .tint(store.settings.effectiveTintColor)
        .preferredColorScheme(store.settings.themeName.colorScheme)
        #if !os(tvOS) && ENABLE_DOWNLOADS
        .onChange(of: cardDownloadService.state) { _, newState in
            switch newState {
            case .done:
                #if os(macOS)
                // Silent reset on macOS — Watch Page pill & Sidebar Downloads badge update live!
                cardDownloadService.reset()
                #else
                cardDownloadAlertItem = DownloadAlertItem(
                    title: String(localized: "Saved to Gallery", bundle: .module),
                    message: String(localized: "Video has been saved to your Photos library.", bundle: .module)
                )
                cardDownloadService.reset()
                #endif
            case .failed(let reason):
                cardDownloadAlertItem = DownloadAlertItem(
                    title: String(localized: "Download Failed", bundle: .module),
                    message: reason
                )
                cardDownloadService.reset()
            default:
                break
            }
        }
        .alert(
            cardDownloadAlertItem?.title ?? "",
            isPresented: Binding(
                get: { cardDownloadAlertItem != nil },
                set: { if !$0 { cardDownloadAlertItem = nil } }
            ),
            presenting: cardDownloadAlertItem
        ) { _ in
            Button("OK") { cardDownloadAlertItem = nil }
        } message: { item in
            Text(item.message)
        }
        #endif
        .sheet(isPresented: .constant(!auth.isSignedIn && requiresAuth)) {
            // Sign-in prompt is shown as a dismissible sheet so users
            // can still browse without being signed in.
            SignInView()
        }
        #if os(iOS)
        // Deep link is handled by MainTabView.onChange(of: browseVM.deepLinkedVideo)
        // which calls playerRouter.open(video:api:). No landscapePlayerCover needed here.
        #elseif !os(macOS) && !os(tvOS)
        .fullScreenCover(item: $browseVM.deepLinkedVideo) { video in
            PlayerView(video: video, api: api)
                .environment(store)
                .environment(auth)
        }
        #endif
    }

    private var requiresAuth: Bool { false }  // guest browsing is allowed
}

// MARK: - AppSection

enum AppSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case search = "Search"
    case library = "Library"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return AppSymbol.home
        case .search: return AppSymbol.search
        case .library: return AppSymbol.library
        case .settings: return AppSymbol.settings
        }
    }

    @MainActor @ViewBuilder
    func destination(api: InnerTubeAPI) -> some View {
        switch self {
        case .home: HomeView(api: api)
        case .search: SearchView()
        case .library: LibraryView()
        case .settings: SettingsView()
        }
    }
}

// MARK: - MainTabView  (iOS / iPadOS)

// Propagates the bottom safe-area inset (tab bar + home indicator) from inside a
// NavigationStack tab to the enclosing MainTabView so the mini player overlay can
// be positioned exactly at the top of the tab bar without hard-coding its height.
private struct TabBarBottomInsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MainTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    @State private var tabBarBottomInset: CGFloat = 0
    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    #if os(iOS)
    @Environment(PlayerStateStore.self) private var playerState
    @Environment(TOSPlayerStateStore.self) private var tosState
    @Environment(PlayerRouter.self) private var playerRouter
    @Environment(BrowseViewModel.self) private var browseVM
    @State private var showSrcSwapSpike = false
    #endif

    var body: some View {
        #if os(iOS)
        // Read these in body so SwiftUI's @Observable tracker registers the dependency.
        // If only accessed inside the Binding.get closure, changes won't trigger a body re-render
        // and updateUIViewController won't be called, so the cover never dismisses.
        let fullScreenVideo: Video? = playerState.presentation == .fullScreen ? playerState.currentVideo : nil
        let _ = rootLog.notice(
            "[MainTabView] body re-render — presentation=\(String(describing: playerState.presentation)) fullScreenVideo=\(fullScreenVideo?.id ?? "nil")"
        )
        let fullScreenBinding = Binding<Video?>(
            get: { fullScreenVideo },
            set: { newValue in
                // Only transition to mini player when the cover is dismissed while
                // presentation is still .fullScreen. If stop() already moved us to
                // .hidden, the async onDismiss callback must not resurrect the mini
                // player by calling minimize() — that is the race condition that
                // caused the mini-player X button to unexpectedly restore fullscreen.
                guard newValue == nil, playerState.presentation == .fullScreen else { return }
                playerState.minimize()
            }
        )
        // TOS full-screen cover binding — mirrors the AVPlayer binding above.
        // When the user swipes down or the system dismisses the cover while TOS is
        // still in .fullScreen, this setter calls minimize() so audio continues in
        // TOSMiniPlayerView. If tosState.stop() already moved us to .hidden the
        // setter is a no-op (guard prevents spurious minimize).
        let tosFullScreenVideo: Video? = tosState.presentation == .fullScreen ? tosState.currentVideo : nil
        let tosFullScreenBinding = Binding<Video?>(
            get: { tosFullScreenVideo },
            set: { newValue in
                guard newValue == nil, tosState.presentation == .fullScreen else { return }
                tosState.minimize()
            }
        )
        #endif
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { section.destination(api: api) }
                    // Capture the bottom safe-area inset as seen from inside the tab
                    // (UITabBarController sets this to tab-bar height + home-indicator).
                    // The value is propagated up to tabBarBottomInset via PreferenceKey
                    // so the mini-player overlay can be positioned above the tab bar.
                    .background {
                        GeometryReader { geo in
                            Color.clear
                                .preference(
                                    key: TabBarBottomInsetKey.self,
                                    value: geo.safeAreaInsets.bottom
                                )
                        }
                    }
                    .tabItem { Label(section.rawValue, systemImage: section.icon) }
                    .tag(section)
                    .accessibilityIdentifier("tab.\(section.rawValue.lowercased())")
            }
        }
        .onPreferenceChange(TabBarBottomInsetKey.self) { tabBarBottomInset = $0 }
        #if os(iOS)
        .background(TabBarLiquidGlassConfigurator(disableLiquidGlass: store.settings.disableLiquidGlass))
        #endif
        .environment(searchVM)
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
        #if os(iOS)
        // App Intents / Spotlight (see AppEntry.handleOpenURL).
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSearch)) { note in
            guard let query = note.userInfo?["query"] as? String else { return }
            selectedTab = .search
            searchVM.query = query
            searchVM.search()
        }
        // HomeView picks the section itself (it owns the chip selection).
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSection)) { _ in
            selectedTab = .home
        }
        // Reserve vertical space so scrollable tab content is not hidden under the
        // mini player. Uses a transparent placeholder rather than the real MiniPlayerView
        // to avoid duplicating the PersistentPlayerHostView UIKit layer across tabs.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Reserve vertical space for whichever mini-player is visible so
            // scrollable content is not obscured (only one can be active at a time).
            if playerState.presentation == .miniPlayer || tosState.presentation == .miniPlayer {
                Color.clear.frame(height: 62)
            }
        }
        // Render the single visible MiniPlayerView above the tab bar.
        // tabBarBottomInset = tab-bar height + home-indicator (e.g. 83 pt on Face ID
        // iPhones), read from inside the NavigationStack where UITabBarController has
        // already baked it into the safe area. The transparent passthrough spacer below
        // the mini player ensures tab-bar items remain tappable.
        .overlay(alignment: .bottom) {
            // Only one mini-player can be active at a time: AVPlayer and TOS are
            // mutually exclusive (onChange stops the other before starting the new one).
            if playerState.presentation == .miniPlayer {
                VStack(spacing: 0) {
                    MiniPlayerView()
                    Color.clear
                    .frame(height: tabBarBottomInset)
                    .allowsHitTesting(false)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.2), value: playerState.presentation)
            } else if tosState.presentation == .miniPlayer {
                VStack(spacing: 0) {
                    TOSMiniPlayerView()
                    Color.clear
                    .frame(height: tabBarBottomInset)
                    .allowsHitTesting(false)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.easeInOut(duration: 0.2), value: tosState.presentation)
            }
        }
        .landscapePlayerCover(item: fullScreenBinding, dismissStore: playerState) { video in
            PlayerView(video: video, api: api)
        }
        // TOS player full-screen cover — presented when tosState.presentation == .fullScreen.
        // TOSPlayerView reads tosState from the environment (injected via AppEntry) so the
        // WKWebView that was created by TOSPlayerStateStore.play(video:api:) is reused here.
        //
        // onFallback (2026-07-12): AVPlayer is disabled on iOS — the AVPlayer branch in
        // PlayerRouter is gone, so calling playerRouter.open() from here would either
        // re-enter TOS (the same embed that just failed) or be a no-op. Either way it
        // hides the error from the user. Just log; the YouTube IFrame renders its own
        // error UI inside the WKWebView. The user closes the player manually (back button
        // → tosState.minimize) and re-taps the video to retry the embed.
        //
        // TEST-ONLY: when `--uitesting-inline-tos` is in launch args, the helper
        // uses a direct SwiftUI `.overlay` instead of `landscapePlayerCover`'s UIKit
        // modal. The cover-present animation hides the WKWebView in the test
        // simulator long enough that YouTube's 5s player-config check times out
        // (error 153). The inline path is full-bleed and the WKWebView is visible
        // from frame 1.
        .landscapePlayerCover(item: tosFullScreenBinding, dismissStore: tosState) { video in
            TOSPlayerView(video: video, api: api) {
                // #158: YouTube's bot check asks to sign in inside the embed, which can't
                // work there. The standard player plays with the app's own sign-in, so
                // this one error still falls back to it on iOS.
                if tosState.vm?.playerError == .signInRequired {
                    rootLog.notice("[RootView] TOS sign-in required for videoId=\(video.id) — opening the standard player")
                    tosState.markFallback(videoId: video.id)
                    playerRouter.open(video: video, api: api)
                    return
                }
                rootLog.notice(
                    "[RootView] TOS onFallback for videoId=\(video.id) — AVPlayer disabled, not routing away. User must close + re-tap to retry."
                )
            }
        }
        .onChange(of: browseVM.deepLinkedVideo) { _, video in
            guard let video else { return }
            playerRouter.open(video: video, api: api)
            browseVM.deepLinkedVideo = nil
        }
        // UI-testing only: invisible button that re-opens the deeplink video in the
        // same session after stop() so testSecondOpenAfterStopPlays can verify the fix.
        // Uses the same browseVM.deepLinkedVideo path as the production deeplink, so
        // the full playerRouter.open() code path is exercised.
        .overlay(alignment: .bottomLeading) {
            let isUITesting = ProcessInfo.processInfo.arguments.contains("--uitesting")
            let deeplinkArg = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("--uitesting-deeplink-video=") })
            let deeplinkID: String? =
                deeplinkArg.map {
                    let id = String($0.dropFirst("--uitesting-deeplink-video=".count))
                    return id.isEmpty ? nil : id
                } ?? nil
            if isUITesting, let id = deeplinkID,
                playerState.presentation == .hidden, tosState.presentation == .hidden
            {
                Button {
                    browseVM.deepLinkedVideo = Video(id: id, title: "", channelTitle: "")
                } label: {
                    Color.clear.frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("uitesting.reopenDeeplinkVideoButton")
            }
        }
        .fullScreenCover(isPresented: $showSrcSwapSpike) {
            ShortsEmbedSrcSwapSpikeView()
        }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("--uitesting-shorts-srcswap-spike") {
                showSrcSwapSpike = true
            }
        }
        #endif
    }
}

// MARK: - MainTVTabView  (tvOS)
// Top-bar TabView is the Apple-recommended navigation pattern for Apple TV.
// Each tab contains a NavigationStack so drill-down is available within each section.

#if os(tvOS)
struct MainTVTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { section.destination(api: api) }
                    .tabItem {
                        Label(section.rawValue, systemImage: section.icon)
                    }
                    .tag(section)
            }
        }
        .environment(searchVM)
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
    }
}
#endif

// MARK: - MainSidebarView  (macOS)

#if os(macOS)
import AppKit

struct MainSidebarView: View {
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.colorScheme) private var colorScheme
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var envDownloadService: VideoDownloadService?
    private var downloadService: VideoDownloadService { envDownloadService ?? .shared }
    #endif

    @State private var searchVM = SearchViewModel()
    @State private var playerCoordinator = MacPlayerCoordinator.shared
    @State private var selectedDestination: MacSidebarDestination = .home
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var savedColumnVisibility: NavigationSplitViewVisibility = .all
    @State private var showSidebarAccountPopover = false
    @State private var miniPlayerDragDelta: CGSize = .zero

    private static let browseItems: [MacSidebarDestination] = [
        .home, .subscriptions, .library, .downloads, .search,
    ]

    private var sidebarSelectionBinding: Binding<MacSidebarDestination?> {
        Binding(
            get: {
                playerCoordinator.presentation == .watchPage ? nil : selectedDestination
            },
            set: { newValue in
                guard let newValue else { return }
                selectSidebarDestination(newValue)
            }
        )
    }

    var body: some View {
        appObservers(
            playerSyncObservers(
                windowObservers(
                    NavigationSplitView(columnVisibility: $columnVisibility) {
                        modernSidebar
                            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 256)
                    } detail: {
                        detailColumn
                    }
                )
            )
        )
    }

    // The modifier chain is split the same way: three small layers instead of one expression.

    private func windowObservers(_ root: some View) -> some View {
        root
            .navigationTitle(store.settings.customHeaderTitle)
            .onChange(of: store.settings.customHeaderTitle, initial: true) { _, newTitle in
                Task { @MainActor in applyWindowTitle(newTitle) }
            }
            .onChange(of: store.settings.macAppIconPreset, initial: true) { _, _ in
                MacAppIconManager.shared.apply(settings: store.settings)
            }
            .onChange(of: store.settings.customAppIconMaskSquircle) { _, _ in
                MacAppIconManager.shared.apply(settings: store.settings)
            }
            .onChange(of: store.settings.customAccentHex) { _, _ in
                if store.settings.macAppIconPreset == .accentMatched {
                    MacAppIconManager.shared.apply(settings: store.settings)
                }
            }
            .onChange(of: store.settings.accentColor) { _, _ in
                if store.settings.macAppIconPreset == .accentMatched {
                    MacAppIconManager.shared.apply(settings: store.settings)
                }
            }
            .onChange(of: store.settings.useCustomAccentColor) { _, _ in
                if store.settings.macAppIconPreset == .accentMatched {
                    MacAppIconManager.shared.apply(settings: store.settings)
                }
            }
            .onChange(of: playerCoordinator.isFullWindowCinema) { _, active in
                if active {
                    savedColumnVisibility = columnVisibility
                    columnVisibility = .detailOnly
                } else {
                    columnVisibility = savedColumnVisibility
                }
            }
    }

    private func playerSyncObservers(_ root: some View) -> some View {
        root
            .onChange(of: store.settings.useTOSPlayerOnMac) { _, _ in
                playerCoordinator.syncSettings(store.settings)
            }
            .onChange(of: store.settings.videoGravityMode) { _, _ in
                playerCoordinator.syncSettings(store.settings)
            }
            .onChange(of: store.settings.macPiPMode) { _, _ in
                playerCoordinator.syncSettings(store.settings)
            }
            .onChange(of: store.settings.preventDisplaySleepDuringPlayback) { _, _ in
                playerCoordinator.syncSettings(store.settings)
            }
    }

    private func appObservers(_ root: some View) -> some View {
        root
            .environment(searchVM)
            .environment(playerCoordinator)
            #if ENABLE_DOWNLOADS
            .environment(DownloadStore.shared)
            .onAppear {
                let dlService = downloadService
                playerCoordinator.onDownloadRequested = { video in
                    dlService.download(video: video)
                }
            }
            #endif
            .onChange(of: browseVM.deepLinkedVideo) { _, video in
                guard let video else { return }
                playerCoordinator.open(
                    video: video,
                    api: api,
                    settings: store.settings,
                    authToken: auth.accessToken,
                    sapisid: auth.sapisid
                )
                browseVM.deepLinkedVideo = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
                selectSidebarDestination(.home)
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
                selectSidebarDestination(.search)
            }
            .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSearch)) { note in
                guard let query = note.userInfo?["query"] as? String else { return }
                searchVM.query = query
                selectSidebarDestination(.search)
                searchVM.search()
            }
            .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSection)) { note in
                guard let raw = note.userInfo?["section"] as? String else { return }
                if raw == BrowseSection.SectionType.subscriptions.rawValue {
                    selectSidebarDestination(.subscriptions)
                } else {
                    selectSidebarDestination(.home)
                }
            }
    }

    @MainActor
    private func applyWindowTitle(_ title: String) {
        for win in NSApplication.shared.windows where win.canBecomeMain {
            win.title = title
        }
    }

    // `body` is split into separate properties: as one expression the type checker gave up
    // ("unable to type-check this expression in reasonable time") once the background grew
    // a third branch.

    private var detailColumn: some View {
        VStack(spacing: 0) {
            if !playerCoordinator.isFullWindowCinema {
                MacTopSearchBarView(
                    searchVM: searchVM,
                    coordinator: playerCoordinator,
                    selectedDestination: Binding(
                        get: { selectedDestination },
                        set: { selectSidebarDestination($0) }
                    )
                )
            }

            GeometryReader { detailGeo in
                ZStack(alignment: .bottomTrailing) {
                    detailPage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(pageBackground)

                    if playerCoordinator.presentation == .miniPlayer {
                        miniPlayer(in: detailGeo.size)
                    }
                }
                // NavigationStack/ScrollView and fill-mode wallpapers must stay
                // inside the page, never paint over the persistent search bar.
                .frame(width: detailGeo.size.width, height: detailGeo.size.height)
                .clipped()
            }
        }
        .ignoresSafeArea(playerCoordinator.isFullWindowCinema ? .all : [])
    }

    @ViewBuilder
    private var detailPage: some View {
        if playerCoordinator.presentation == .watchPage {
            watchPageView
        } else {
            destinationContainer(for: selectedDestination)
                .environment(playerCoordinator)
        }
    }

    @ViewBuilder
    private var pageBackground: some View {
        if playerCoordinator.isFullWindowCinema {
            Color.black
        } else if store.settings.hasActiveMacBackground {
            MacAppBackgroundView(
                preset: store.settings.macBackgroundPreset,
                dimming: store.settings.macBackgroundDimming,
                blur: store.settings.macBackgroundBlur,
                imageToken: store.settings.macBackgroundImageToken
            )
        } else {
            store.settings.surfaceBackground(for: colorScheme) ?? Color.primary.opacity(0.05)
        }
    }

    @ViewBuilder
    private func miniPlayer(in detailSize: CGSize) -> some View {
        if playerCoordinator.presentation == .miniPlayer {
            let clamped = clampedMiniPlayerOffset(
                savedX: store.settings.miniPlayerOffsetX,
                savedY: store.settings.miniPlayerOffsetY,
                delta: miniPlayerDragDelta,
                in: detailSize
            )
            let hasMoved = abs(store.settings.miniPlayerOffsetX) > 2
                || abs(store.settings.miniPlayerOffsetY) > 2
            MacMiniPlayerView(
                coordinator: playerCoordinator,
                isCustomPositioned: hasMoved,
                onDragChanged: { translation in
                    miniPlayerDragDelta = translation
                },
                onDragEnded: { translation in
                    let finalOffset = clampedMiniPlayerOffset(
                        savedX: store.settings.miniPlayerOffsetX,
                        savedY: store.settings.miniPlayerOffsetY,
                        delta: translation,
                        in: detailSize
                    )
                    store.settings.miniPlayerOffsetX = Double(finalOffset.width)
                    store.settings.miniPlayerOffsetY = Double(finalOffset.height)
                    miniPlayerDragDelta = .zero
                },
                onResetPosition: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        store.settings.miniPlayerOffsetX = 0
                        store.settings.miniPlayerOffsetY = 0
                        miniPlayerDragDelta = .zero
                    }
                }
            )
            .padding(20)
            .offset(x: clamped.width, y: clamped.height)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - Native macOS Sidebar with Pinned Account Footer

    private var modernSidebar: some View {
        List(selection: sidebarSelectionBinding) {
            Section("Browse") {
                ForEach(Self.browseItems) { item in
                    HStack(spacing: 6) {
                        Label(item.title, systemImage: selectedDestination == item ? item.activeIcon : item.icon)
                        Spacer(minLength: 4)
                        #if ENABLE_DOWNLOADS
                        if item == .downloads {
                            if downloadService.state.isActive {
                                ProgressView()
                                    .controlSize(.mini)
                            } else if !DownloadStore.shared.entries.isEmpty {
                                Text("\(DownloadStore.shared.entries.count)")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                        }
                        #endif
                    }
                    .tag(item)
                    .accessibilityIdentifier("sidebar.\(item.rawValue)")
                }
            }

            Section("Customize") {
                Label(
                    MacSidebarDestination.settings.title,
                    systemImage: selectedDestination == .settings
                        ? MacSidebarDestination.settings.activeIcon
                        : MacSidebarDestination.settings.icon
                )
                .tag(MacSidebarDestination.settings)
                .accessibilityIdentifier("sidebar.settings")
            }

            if playerCoordinator.currentVideo != nil {
                Section("Now Playing") {
                    Button {
                        playerCoordinator.expandToWatchPage()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: playerCoordinator.isPiPActive ? "pip.fill" : "play.tv.fill")
                                .foregroundStyle(store.settings.resolvedAccentColor)
                            Text(playerCoordinator.displayTitle)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(store.settings.customHeaderTitle)
        .safeAreaInset(edge: .bottom) {
            sidebarAccountFooter
        }
    }

    private func clampedMiniPlayerOffset(
        savedX: Double,
        savedY: Double,
        delta: CGSize,
        in containerSize: CGSize
    ) -> CGSize {
        let cardW: CGFloat = 368
        let cardH: CGFloat = 270
        let minX = -max(0, containerSize.width - cardW - 36)
        let minY = -max(0, containerSize.height - cardH - 36)
        let rawX = CGFloat(savedX) + delta.width
        let rawY = CGFloat(savedY) + delta.height
        return CGSize(
            width: min(0, max(minX, rawX)),
            height: min(0, max(minY, rawY))
        )
    }

    private var sidebarAccountFooter: some View {
        VStack(spacing: 8) {
            Divider()
            Button {
                showSidebarAccountPopover.toggle()
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: auth.accountAvatarURL) { phase in
                        if case .success(let img) = phase {
                            img.resizable().scaledToFill()
                        } else {
                            Circle()
                                .fill(store.settings.resolvedAccentColor.opacity(0.2))
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(store.settings.resolvedAccentColor)
                                )
                        }
                    }
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 1) {
                        Text(
                            auth.isSignedIn
                                ? (auth.activeChannel?.name ?? auth.accountName ?? "Account")
                                : "Guest Mode"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                        Text(
                            auth.savedAccounts.count > 1
                                ? "\(auth.savedAccounts.count) accounts · Switch"
                                : (auth.isSignedIn ? "Switch / Add account" : "Sign in with Google")
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .popover(isPresented: $showSidebarAccountPopover, arrowEdge: .trailing) {
                AccountSwitcherPopoverView()
            }
        }
    }

    private var watchPageView: some View {
        MacWatchView(
            coordinator: playerCoordinator,
            onOpenChannel: { channelId in
                playerCoordinator.minimizeOrNavigateAway(settings: store.settings)
                selectedDestination = .home
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    NotificationCenter.default.post(
                        name: .openChannel,
                        object: nil,
                        userInfo: ["channelId": channelId, "channelTitle": ""]
                    )
                }
            },
            onMinimizeToBrowse: {
                playerCoordinator.minimizeOrNavigateAway(settings: store.settings)
            }
        )
    }

    private func selectSidebarDestination(_ destination: MacSidebarDestination) {
        if playerCoordinator.presentation == .watchPage {
            playerCoordinator.minimizeOrNavigateAway(settings: store.settings)
        }
        selectedDestination = destination
    }

    @ViewBuilder
    private func destinationContainer(for destination: MacSidebarDestination) -> some View {
        switch destination {
        case .home:
            NavigationStack {
                HomeView(api: api, initialSectionType: .home)
            }
            .id(MacSidebarDestination.home)
        case .subscriptions:
            NavigationStack {
                HomeView(api: api, initialSectionType: .subscriptions)
            }
            .id(MacSidebarDestination.subscriptions)
        case .library:
            NavigationStack {
                LibraryView()
            }
            .id(MacSidebarDestination.library)
        case .downloads:
            #if ENABLE_DOWNLOADS
            NavigationStack {
                DownloadsView()
                    .environment(DownloadStore.shared)
            }
            .id(MacSidebarDestination.downloads)
            #else
            NavigationStack {
                LibraryView()
            }
            .id(MacSidebarDestination.downloads)
            #endif
        case .search:
            NavigationStack {
                SearchView()
            }
            .id(MacSidebarDestination.search)
        case .settings:
            SettingsView()
                .id(MacSidebarDestination.settings)
        }
    }
}
#endif
