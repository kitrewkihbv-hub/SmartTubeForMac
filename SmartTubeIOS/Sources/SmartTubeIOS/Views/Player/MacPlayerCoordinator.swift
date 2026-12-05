#if os(macOS)
import AppKit
import AVFoundation
import AVKit
import Foundation
import Observation
import SmartTubeIOSCore
import os

private let macCoordLog = Logger(subsystem: "com.void.smarttube.app", category: "MacPlayerCoordinator")

// MARK: - MacPlayerCoordinator

/// Owns the active macOS playback session so videos play inside the YouTube-style Watch Page
/// and transition seamlessly between Watch Page, Theater Mode, Docked Mini-Player, and
/// Floating Always-on-Top Picture-in-Picture without reloading.
@MainActor
@Observable
public final class MacPlayerCoordinator {
    /// Shared singleton owned by `MainSidebarView` on macOS so views pushed onto
    /// `NavigationStack` via `.navigationDestination` (`ChannelView`, `PlaylistView`, etc.)
    /// always resolve the live coordinator even if AppKit's pushed `NSHostingController`
    /// drops custom `@Observable` environment values.
    public static let shared = MacPlayerCoordinator()

    public enum Presentation: Sendable {
        case hidden
        case watchPage
        case miniPlayer
    }

    public var presentation: Presentation = .hidden
    public private(set) var currentVideo: Video?
    public private(set) var isUsingTOSPlayer: Bool = true
    public var isTheaterMode: Bool = false
    public var isFullWindowCinema: Bool = false
    /// `true` when SmartTube's custom App Floating PiP (`MacPiPWindowController`) owns the video view.
    public private(set) var isPiPActive: Bool = false
    /// `true` when Apple's native macOS System PiP (`PIP.framework` via WebKit or AVKit) is active.
    public private(set) var isSystemPiPActive: Bool = false
    /// `true` when either macOS Native PiP or SmartTube App PiP is active.
    public var isAnyPiPActive: Bool { isPiPActive || isSystemPiPActive }
    public private(set) var webViewReattachToken: Int = 0

    public private(set) var watchDetails: WatchDetails?
    public private(set) var isLoadingDetails: Bool = false
    public private(set) var returnDislikes: ReturnDislikeVotes?
    public private(set) var liveChat: LiveChatController?
    public private(set) var historyStack: [Video] = []
    public private(set) var queueVideos: [Video] = []

    var tosVM: TOSPlayerViewModel?
    var googleVM: MacGooglePlayerViewModel?
    var avVM: PlaybackViewModel?
    /// Callback wired by RootView / WatchView to trigger an offline download of the active video.
    public var onDownloadRequested: ((Video) -> Void)?

    // Per playback session: never automatically return to a failed embed.
    private var failedEmbed = false

    private var detailsTask: Task<Void, Never>?
    private var pipController: MacPiPWindowController?
    @ObservationIgnored private var avSystemPiPController: AVPictureInPictureController?
    @ObservationIgnored private var avSystemPiPDelegate: MacSystemAVPiPDelegate?
    private var lastAPI: InnerTubeAPI?
    private var lastSettings: AppSettings = AppSettings()
    private var lastAuthToken: String?
    private var lastSAPISID: String?
    /// When `true`, holds a display-sleep activity assertion while a video is actively playing.
    /// Defaults to `false` so watching a video to fall asleep still lets the screen turn off.
    public var preventDisplaySleepDuringPlayback: Bool = false
    private var enteredNativeFullScreen: Bool = false
    @ObservationIgnored nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []

    public init() {
        MacNowPlayingManager.shared.bind(to: self)
        let exitNote = NotificationCenter.default.addObserver(
            forName: Notification.Name("com.smarttube.macExitFullscreen"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.exitTrueFullscreen()
            }
        }
        let fsEnterNote = NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentVideo != nil,
                    self.mainAppWindow()?.styleMask.contains(.fullScreen) == true
                else { return }
                if !self.isFullWindowCinema {
                    self.enteredNativeFullScreen = true
                    self.presentation = .watchPage
                    self.isFullWindowCinema = true
                }
                self.applyCinemaWindowChrome(active: true)
            }
        }
        let fsExitNote = NotificationCenter.default.addObserver(
            forName: NSWindow.willExitFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isFullWindowCinema else { return }
                self.enteredNativeFullScreen = false
                self.isFullWindowCinema = false
                self.webViewReattachToken &+= 1
                self.applyCinemaWindowChrome(active: false)
            }
        }
        windowObservers = [exitNote, fsEnterNote, fsExitNote]
    }

    deinit {
        for obs in windowObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - Computed Unified Playback Properties

    public var displayTitle: String {
        if let detailsTitle = watchDetails?.title, !detailsTitle.isEmpty {
            return detailsTitle
        }
        if let video = currentVideo {
            if lastSettings.deArrowEnabled, let deArrow = video.deArrowTitle, !deArrow.isEmpty {
                return deArrow
            }
            if !video.title.isEmpty { return video.title }
        }
        return avVM?.playerInfo?.video.title ?? "Playing Video"
    }

    public var displayChannelTitle: String {
        if let ch = watchDetails?.channelTitle, !ch.isEmpty { return ch }
        if let ch = currentVideo?.channelTitle, !ch.isEmpty { return ch }
        return avVM?.playerInfo?.video.channelTitle ?? ""
    }

    public var displayChannelId: String? {
        watchDetails?.channelId ?? currentVideo?.channelId ?? avVM?.playerInfo?.video.channelId
    }

    public var currentPlaybackTime: Double {
        if isUsingTOSPlayer {
            return tosVM?.currentTime ?? 0
        }
        if let googleVM {
            return googleVM.currentTime
        }
        return avVM?.currentTime ?? 0
    }

    public var currentDuration: Double {
        if isUsingTOSPlayer {
            return tosVM?.duration ?? currentVideo?.duration ?? 0
        }
        if let googleVM {
            return googleVM.duration > 0 ? googleVM.duration : (currentVideo?.duration ?? 0)
        }
        return avVM?.duration ?? currentVideo?.duration ?? 0
    }

    public var isActivelyPlaying: Bool {
        if isUsingTOSPlayer {
            let state = tosVM?.playerState ?? .unstarted
            return state == .playing || state == .buffering
        }
        if let googleVM {
            return googleVM.isPlaying
        }
        return avVM?.isPlaying == true
    }

    public var relatedVideos: [Video] {
        if isUsingTOSPlayer {
            return tosVM?.relatedVideos ?? []
        }
        if let googleVM {
            return googleVM.relatedVideos
        }
        return avVM?.relatedVideos ?? []
    }

    public var chapters: [Chapter] {
        let vmChapters: [Chapter]
        if isUsingTOSPlayer {
            vmChapters = tosVM?.chapters ?? []
        } else if let googleVM {
            vmChapters = googleVM.chapters
        } else {
            vmChapters = avVM?.chapters ?? []
        }
        if !vmChapters.isEmpty { return vmChapters }
        return watchDetails?.chapters ?? []
    }

    public var commentsList: [Comment] {
        if isUsingTOSPlayer {
            return tosVM?.comments.comments ?? []
        }
        if let googleVM {
            return googleVM.comments.comments
        }
        return avVM?.comments.comments ?? []
    }

    public var isLoadingComments: Bool {
        if isUsingTOSPlayer {
            return tosVM?.comments.isLoading == true
        }
        if let googleVM {
            return googleVM.comments.isLoading
        }
        return avVM?.comments.isLoading == true
    }

    public var likeStatus: LikeStatus {
        if isUsingTOSPlayer {
            return tosVM?.likeStatus ?? .none
        }
        if let googleVM {
            return googleVM.likeStatus
        }
        return avVM?.likeStatus ?? .none
    }

    public var sponsorSegments: [SponsorSegment] {
        if isUsingTOSPlayer {
            return tosVM?.sponsorSegments ?? []
        }
        if let googleVM {
            return googleVM.sponsorSegments
        }
        return avVM?.sponsorSegments ?? []
    }

    public var hasPreviousVideo: Bool {
        !historyStack.isEmpty
    }

    public var hasNextVideo: Bool {
        !relatedVideos.isEmpty || !queueVideos.isEmpty
    }

    public var videoGravityForCurrentSettings: AVLayerVideoGravity {
        lastSettings.videoGravityMode.avGravity
    }

    // MARK: - Open & Lifecycle

    public func open(
        video: Video,
        api: InnerTubeAPI,
        settings: AppSettings,
        authToken: String?,
        sapisid: String?,
        pushHistory: Bool = true,
        forceBuiltIn: Bool = false
    ) {
        lastAPI = api
        lastSettings = settings
        lastAuthToken = authToken
        lastSAPISID = sapisid
        preventDisplaySleepDuringPlayback = settings.preventDisplaySleepDuringPlayback

        var effectiveVideo = video
        if let localURL = effectiveVideo.localFileURL {
            let size = (try? FileManager.default.attributesOfItem(atPath: localURL.path)[.size] as? Int64) ?? 0
            if size < 4096 {
                let head = (try? FileHandle(forReadingFrom: localURL).read(upToCount: 32)) ?? Data()
                let prefix = String(data: head, encoding: .utf8) ?? ""
                if size == 0 || prefix.hasPrefix("http") {
                    #if ENABLE_DOWNLOADS
                    DownloadStore.shared.remove(videoId: effectiveVideo.id)
                    #endif
                    effectiveVideo.localFileURL = nil
                    #if ENABLE_DOWNLOADS
                    VideoDownloadService.shared.download(video: effectiveVideo)
                    #endif
                }
            }
        }
        let isLocalOfflineVideo = (effectiveVideo.localFileURL != nil)
        if !forceBuiltIn && !isLocalOfflineVideo && settings.macExternalPlayer != .builtIn {
            if isActivelyPlaying {
                togglePlayPause()
            }
            _ = Self.openInExternalPlayer(settings.macExternalPlayer, videoId: effectiveVideo.id, timestamp: 0)
            return
        }

        if currentVideo?.id == effectiveVideo.id,
            !isLocalOfflineVideo,
            tosVM != nil || googleVM != nil || avVM != nil
        {
            if isPiPActive {
                closePiPWindowOnly()
            }
            presentation = .watchPage
            webViewReattachToken &+= 1
            return
        }

        if pushHistory, let previous = currentVideo, previous.id != effectiveVideo.id {
            historyStack.append(previous)
            if historyStack.count > 30 {
                historyStack.removeFirst()
            }
        }

        tearDownEngines()

        failedEmbed = false
        currentVideo = effectiveVideo
        watchDetails = nil
        returnDislikes = nil
        isFullWindowCinema = false
        isTheaterMode = settings.defaultTheaterMode
        presentation = .watchPage

        // Offline downloaded videos ALWAYS open instantaneously in the Google HTML5 Direct Player
        let useTOS = isLocalOfflineVideo ? false : settings.useTOSPlayerOnMac
        startEngine(
            useTOS: useTOS,
            video: effectiveVideo,
            startTime: 0,
            api: api,
            settings: settings,
            authToken: authToken,
            sapisid: sapisid
        )
        if !isLocalOfflineVideo {
            loadWatchMetadata(for: effectiveVideo, api: api, settings: settings)
        }
        refreshQueueSnapshot()
    }

    /// Switches between the YouTube Embed (TOS) engine and the Direct Stream (AVPlayer) engine
    /// while preserving the current playback timestamp.
    public func switchEngine(useTOS: Bool) {
        guard let video = currentVideo, let api = lastAPI else { return }
        guard useTOS != isUsingTOSPlayer else { return }
        let resumeAt = currentPlaybackTime
        tearDownEngines()
        startEngine(
            useTOS: useTOS,
            video: video,
            startTime: resumeAt,
            api: api,
            settings: lastSettings,
            authToken: lastAuthToken,
            sapisid: lastSAPISID
        )
        webViewReattachToken &+= 1
        macCoordLog.notice(
            "Switched engine useTOS=\(useTOS, privacy: .public) at \(resumeAt, format: .fixed(precision: 1))s"
        )
    }

    /// Keeps coordinator settings in sync with SettingsStore and live-switches engines if changed.
    public func syncSettings(_ settings: AppSettings) {
        let isLocalOffline = (currentVideo?.localFileURL != nil)
        let engineChanged = !isLocalOffline && (settings.useTOSPlayerOnMac != isUsingTOSPlayer)
        let sleepChanged = settings.preventDisplaySleepDuringPlayback != preventDisplaySleepDuringPlayback
        lastSettings = settings
        preventDisplaySleepDuringPlayback = settings.preventDisplaySleepDuringPlayback
        tosVM?.updateSettings(settings)
        googleVM?.updateSettings(settings)
        avVM?.updateSettings(settings)
        if engineChanged, currentVideo != nil {
            switchEngine(useTOS: settings.useTOSPlayerOnMac)
        }
        if sleepChanged {
            MacNowPlayingManager.shared.refreshDisplaySleepActivity()
        }
    }

    /// Pauses built-in playback and hands the active video off to an external macOS media player.
    @discardableResult
    public func handOffCurrentVideo(to externalPlayer: AppSettings.MacExternalPlayer) -> Bool {
        guard let video = currentVideo else { return false }
        let resumeAt = currentPlaybackTime
        if isActivelyPlaying {
            togglePlayPause()
        }
        return Self.openInExternalPlayer(externalPlayer, videoId: video.id, timestamp: resumeAt)
    }

    /// Opens a YouTube video in an external macOS media player (IINA, VLC, mpv, or Default Browser).
    @discardableResult
    public static func openInExternalPlayer(
        _ target: AppSettings.MacExternalPlayer,
        videoId: String,
        timestamp: Double = 0
    ) -> Bool {
        let secs = max(0, Int(timestamp.rounded()))
        let watchURLString = secs > 2
            ? "https://www.youtube.com/watch?v=\(videoId)&t=\(secs)s"
            : "https://www.youtube.com/watch?v=\(videoId)"
        guard let watchURL = URL(string: watchURLString) else { return false }
        let encodedWatch = watchURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            ?? watchURLString

        switch target {
        case .builtIn:
            return false

        case .iina:
            if let schemeURL = URL(string: "iina://weblink?url=\(encodedWatch)"),
                NSWorkspace.shared.urlForApplication(toOpen: schemeURL) != nil
            {
                return NSWorkspace.shared.open(schemeURL)
            }
            for appPath in ["/Applications/IINA.app", NSHomeDirectory() + "/Applications/IINA.app"]
            where FileManager.default.fileExists(atPath: appPath) {
                NSWorkspace.shared.open(
                    [watchURL],
                    withApplicationAt: URL(fileURLWithPath: appPath),
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return true
            }
            return NSWorkspace.shared.open(watchURL)

        case .vlc:
            for appPath in ["/Applications/VLC.app", NSHomeDirectory() + "/Applications/VLC.app"]
            where FileManager.default.fileExists(atPath: appPath) {
                NSWorkspace.shared.open(
                    [watchURL],
                    withApplicationAt: URL(fileURLWithPath: appPath),
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return true
            }
            if let schemeURL = URL(string: "vlc://\(watchURLString)"),
                NSWorkspace.shared.urlForApplication(toOpen: schemeURL) != nil
            {
                return NSWorkspace.shared.open(schemeURL)
            }
            return NSWorkspace.shared.open(watchURL)

        case .mpv:
            for appPath in ["/Applications/mpv.app", NSHomeDirectory() + "/Applications/mpv.app"]
            where FileManager.default.fileExists(atPath: appPath) {
                NSWorkspace.shared.open(
                    [watchURL],
                    withApplicationAt: URL(fileURLWithPath: appPath),
                    configuration: NSWorkspace.OpenConfiguration()
                )
                return true
            }
            for binPath in ["/opt/homebrew/bin/mpv", "/usr/local/bin/mpv"]
            where FileManager.default.isExecutableFile(atPath: binPath) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: binPath)
                proc.arguments = secs > 2 ? ["--start=+\(secs)", watchURLString] : [watchURLString]
                try? proc.run()
                return true
            }
            if let schemeURL = URL(string: "mpv://\(encodedWatch)"),
                NSWorkspace.shared.urlForApplication(toOpen: schemeURL) != nil
            {
                return NSWorkspace.shared.open(schemeURL)
            }
            return NSWorkspace.shared.open(watchURL)

        case .browser:
            return NSWorkspace.shared.open(watchURL)
        }
    }

    /// Triggered when the TOS IFrame hits a fatal embed error (101/150/153).
    public func fallbackToStandardEngineIfNeeded() {
        guard isUsingTOSPlayer else { return }
        failedEmbed = true
        switchEngine(useTOS: false)
    }

    /// Docks the active video into the bottom-right Mini-Player (or stops if disabled in Settings).
    public func minimizeOrNavigateAway(settings: AppSettings) {
        guard currentVideo != nil else { return }
        if isFullWindowCinema {
            exitTrueFullscreen()
        }
        if settings.autoPiPOnNavigateAway && settings.pipEnabled {
            presentation = .miniPlayer
            if !isPiPActive { togglePiP() }
            return
        }
        if settings.miniPlayerEnabled {
            presentation = .miniPlayer
            webViewReattachToken &+= 1
        } else {
            stopAndClose()
        }
    }

    // MARK: - True Edge-to-Edge macOS Fullscreen

    public func toggleTrueFullscreen() {
        if isFullWindowCinema {
            exitTrueFullscreen()
        } else {
            enterTrueFullscreen()
        }
    }

    public func enterTrueFullscreen() {
        guard currentVideo != nil else { return }
        if isPiPActive {
            closePiPWindowOnly()
        }
        presentation = .watchPage
        isFullWindowCinema = true
        applyCinemaWindowChrome(active: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self, self.isFullWindowCinema else { return }
            self.webViewReattachToken &+= 1
        }
    }

    public func exitTrueFullscreen() {
        guard isFullWindowCinema else { return }
        isFullWindowCinema = false
        applyCinemaWindowChrome(active: false)
        enteredNativeFullScreen = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.webViewReattachToken &+= 1
        }
    }

    private func mainAppWindow() -> NSWindow? {
        NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain }
            ?? NSApp.mainWindow
            ?? NSApp.keyWindow
    }

    private func applyCinemaWindowChrome(active: Bool) {
        guard let win = mainAppWindow() else { return }
        if active {
            win.toolbar?.isVisible = false
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.styleMask.insert(.fullSizeContentView)
            win.standardWindowButton(.closeButton)?.isHidden = true
            win.standardWindowButton(.miniaturizeButton)?.isHidden = true
            win.standardWindowButton(.zoomButton)?.isHidden = true
        } else {
            win.titlebarAppearsTransparent = false
            win.titleVisibility = .visible
            win.toolbar?.isVisible = true
            win.standardWindowButton(.closeButton)?.isHidden = false
            win.standardWindowButton(.miniaturizeButton)?.isHidden = false
            win.standardWindowButton(.zoomButton)?.isHidden = false
        }
    }

    /// Expands from Mini-Player back to the full Watch Page.
    public func expandToWatchPage() {
        guard currentVideo != nil else { return }
        if isPiPActive {
            closePiPWindowOnly()
        }
        presentation = .watchPage
        webViewReattachToken &+= 1
    }

    /// Stops playback completely and hides Watch Page, Mini-Player, and PiP.
    public func stopAndClose() {
        if isPiPActive {
            pipController?.close()
            pipController = nil
            isPiPActive = false
        }
        detailsTask?.cancel()
        detailsTask = nil
        liveChat?.stop()
        liveChat = nil
        tearDownEngines()
        currentVideo = nil
        watchDetails = nil
        returnDislikes = nil
        isFullWindowCinema = false
        isSystemPiPActive = false
        presentation = .hidden
        MacNowPlayingManager.shared.refreshDisplaySleepActivity()
    }

    // MARK: - Picture-in-Picture (macOS System PiP + SmartTube App Floating PiP)

    /// Attaches the active `AVPlayerLayer` so Direct Stream playback can enter
    /// Apple's native macOS System Picture-in-Picture via `AVPictureInPictureController`.
    func attachAVPlayerLayer(_ layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if avSystemPiPController?.playerLayer === layer { return }
        let controller = AVPictureInPictureController(playerLayer: layer)
        let delegate = MacSystemAVPiPDelegate { [weak self] active in
            Task { @MainActor [weak self] in
                self?.isSystemPiPActive = active
            }
        }
        controller?.delegate = delegate
        avSystemPiPDelegate = delegate
        avSystemPiPController = controller
    }

    /// Toggles SmartTube's movable & resizable floating App Picture-in-Picture window.
    public func togglePiP(preferredMode: AppSettings.MacPiPMode? = nil) {
        guard currentVideo != nil else { return }

        if isPiPActive {
            closePiPWindowOnly()
            DispatchQueue.main.async { [weak self] in
                self?.webViewReattachToken &+= 1
            }
            return
        }

        if isSystemPiPActive {
            if isUsingTOSPlayer {
                tosVM?.toggleMacNativePiP()
            } else {
                avSystemPiPController?.stopPictureInPicture()
            }
            isSystemPiPActive = false
            return
        }

        openAppFloatingPiPWindow()
    }

    private func openAppFloatingPiPWindow() {
        if isFullWindowCinema {
            exitTrueFullscreen()
        }
        let controller = pipController ?? MacPiPWindowController(coordinator: self)
        pipController = controller
        // Flip isPiPActive first so Watch Page / Mini-Player unmounts its host view
        // before the opaque PiP NSPanel claims the shared WKWebView on the next tick.
        isPiPActive = true
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let self, self.isPiPActive else { return }
            controller?.show()
            self.webViewReattachToken &+= 1
        }
    }

    func restoreFromPiPToWatchPage() {
        closePiPWindowOnly()
        presentation = .watchPage
        DispatchQueue.main.async { [weak self] in
            self?.webViewReattachToken &+= 1
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func handlePiPWindowClosed() {
        guard isPiPActive else { return }
        isPiPActive = false
        pipController = nil
        DispatchQueue.main.async { [weak self] in
            self?.webViewReattachToken &+= 1
        }
    }

    private func closePiPWindowOnly() {
        pipController?.close()
        pipController = nil
        isPiPActive = false
    }

    // MARK: - Transport & Social Actions

    public func togglePlayPause() {
        if isUsingTOSPlayer, let tosVM {
            if isActivelyPlaying {
                tosVM.pause()
            } else {
                tosVM.play()
            }
        } else if let googleVM {
            googleVM.togglePlayPause()
        } else if let avVM {
            avVM.togglePlayPause()
        }
        MacNowPlayingManager.shared.refreshDisplaySleepActivity()
    }

    public func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        if isUsingTOSPlayer {
            tosVM?.seekTo(clamped)
        } else if let googleVM {
            googleVM.seek(to: clamped)
        } else {
            avVM?.seek(to: clamped)
        }
    }

    public func seekRelative(_ delta: Double) {
        if isUsingTOSPlayer {
            tosVM?.seekRelative(delta)
        } else if let googleVM {
            googleVM.seekRelative(delta)
        } else {
            avVM?.seekRelative(seconds: delta)
        }
    }

    public func setPlaybackSpeed(_ speed: Double) {
        if isUsingTOSPlayer {
            tosVM?.setPlaybackRate(speed)
        } else if let googleVM {
            googleVM.setPlaybackSpeed(speed)
        } else {
            avVM?.setPlaybackSpeed(speed)
        }
    }

    public func toggleLike() {
        if isUsingTOSPlayer {
            tosVM?.like()
        } else if let googleVM {
            googleVM.like()
        } else {
            avVM?.like()
        }
    }

    public func toggleDislike() {
        if isUsingTOSPlayer {
            tosVM?.dislike()
        } else if let googleVM {
            googleVM.dislike()
        } else {
            avVM?.dislike()
        }
    }

    /// Resolves and opens the direct stream URL in Google Chrome (or default browser).
    @discardableResult
    public func openDirectStreamInGoogleChrome() -> Bool {
        if let googleVM {
            if isActivelyPlaying { googleVM.pause() }
            return googleVM.openCurrentStreamInGoogleChrome()
        }
        guard let video = currentVideo else { return false }
        if isActivelyPlaying { togglePlayPause() }
        if let api = lastAPI {
            let vid = video.id
            let resumeSec = max(0, Int(currentPlaybackTime.rounded()))
            Task { @MainActor in
                if let directURL = await MacGooglePlayerViewModel.resolveDirectBrowserMP4URL(videoId: vid, api: api) {
                    _ = MacGooglePlayerViewModel.openURLPreferringGoogleChrome(directURL)
                } else {
                    let watchStr = resumeSec > 2
                        ? "https://www.youtube.com/watch?v=\(vid)&t=\(resumeSec)s"
                        : "https://www.youtube.com/watch?v=\(vid)"
                    if let watchURL = URL(string: watchStr) {
                        _ = MacGooglePlayerViewModel.openURLPreferringGoogleChrome(watchURL)
                    }
                }
            }
            return true
        }
        if let watchURL = URL(string: "https://www.youtube.com/watch?v=\(video.id)") {
            return MacGooglePlayerViewModel.openURLPreferringGoogleChrome(watchURL)
        }
        return false
    }

    public func playPrevious() {
        guard let prev = historyStack.popLast(), let api = lastAPI else { return }
        open(
            video: prev,
            api: api,
            settings: lastSettings,
            authToken: lastAuthToken,
            sapisid: lastSAPISID,
            pushHistory: false
        )
    }

    public func playNext() {
        guard let api = lastAPI else { return }
        if let queued = queueVideos.first {
            Task {
                await CurrentQueueStore.shared.remove(at: 0)
                self.refreshQueueSnapshot()
            }
            open(
                video: queued,
                api: api,
                settings: lastSettings,
                authToken: lastAuthToken,
                sapisid: lastSAPISID
            )
            return
        }
        let candidates = relatedVideos
        guard !candidates.isEmpty else { return }
        let chosen = lastSettings.shuffleEnabled ? (candidates.randomElement() ?? candidates[0]) : candidates[0]
        open(
            video: chosen,
            api: api,
            settings: lastSettings,
            authToken: lastAuthToken,
            sapisid: lastSAPISID
        )
    }

    public func refreshComments() {
        guard let videoId = currentVideo?.id else { return }
        if isUsingTOSPlayer {
            tosVM?.loadComments()
        } else if let googleVM {
            googleVM.comments.load(videoId: videoId)
        } else {
            avVM?.comments.load(videoId: videoId)
        }
    }

    public func refreshQueueSnapshot() {
        Task {
            let items = await CurrentQueueStore.shared.videos
            self.queueVideos = items
        }
    }

    public func addToQueue(_ video: Video) {
        Task {
            await CurrentQueueStore.shared.append(video)
            self.refreshQueueSnapshot()
        }
    }

    public func removeFromQueue(videoId: String) {
        Task {
            let current = await CurrentQueueStore.shared.videos
            if let idx = current.firstIndex(where: { $0.id == videoId }) {
                await CurrentQueueStore.shared.remove(at: idx)
            }
            self.refreshQueueSnapshot()
        }
    }

    // MARK: - Private Engine Setup

    private func startEngine(
        useTOS: Bool,
        video: Video,
        startTime: Double,
        api: InnerTubeAPI,
        settings: AppSettings,
        authToken: String?,
        sapisid: String?
    ) {
        isUsingTOSPlayer = useTOS
        if useTOS {
            let vm = TOSPlayerViewModel(
                videoId: video.id,
                title: video.title,
                channelId: video.channelId,
                channelTitle: video.channelTitle,
                thumbnailURL: video.thumbnailURL,
                playlistId: video.playlistId,
                playlistIndex: video.playlistIndex,
                startTime: startTime,
                api: api
            )
            vm.updateSettings(settings)
            vm.setNavigationContext(hasPrevious: !historyStack.isEmpty)
            vm.onPlayNext = { [weak self] nextVideo in
                guard let self, let api = self.lastAPI else { return }
                self.open(
                    video: nextVideo,
                    api: api,
                    settings: self.lastSettings,
                    authToken: self.lastAuthToken,
                    sapisid: self.lastSAPISID
                )
            }
            vm.onPlayPrevious = { [weak self] in
                self?.playPrevious()
            }
            vm.onToggleFullscreen = { [weak self] in
                self?.toggleTrueFullscreen()
            }
            vm.onNativePiPStateChanged = { [weak self] active in
                self?.isSystemPiPActive = active
            }
            tosVM = vm
            Task { @MainActor in
                await vm.prepareAuthentication(token: authToken, sapisid: sapisid)
                // Safety fallback if the view Started in PiP before Watch Page mounted:
                try? await Task.sleep(for: .milliseconds(350))
                vm.startIfNeededWhenWindowReady()
                let savedPos = startTime > 0
                    ? startTime
                    : (await VideoStateStore.shared.state(for: video.id)?.position ?? 0)
                if savedPos > 1 {
                    for _ in 0..<24 {
                        try? await Task.sleep(for: .milliseconds(250))
                        if vm.isReady {
                            vm.seekTo(savedPos)
                            break
                        }
                    }
                }
            }
            vm.loadComments()
        } else {
            let vm = MacGooglePlayerViewModel(
                video: video,
                startTime: startTime,
                api: api,
                settings: settings
            )
            vm.onToggleFullscreen = { [weak self] in
                self?.toggleTrueFullscreen()
            }
            vm.onTogglePiP = { [weak self] in
                self?.togglePiP()
            }
            vm.onRequestDownload = { [weak self] in
                guard let self, let v = self.currentVideo else { return }
                self.onDownloadRequested?(v)
            }
            vm.onOpenInChrome = { [weak self] in
                _ = self?.openDirectStreamInGoogleChrome()
            }
            vm.onVideoEnded = { [weak self] in
                guard let self else { return }
                if self.lastSettings.autoplayEnabled && self.currentVideo?.localFileURL == nil {
                    self.playNext()
                }
            }
            vm.onUnplayableFallbackToTOS = { [weak self] in
                guard let self,
                      !self.isUsingTOSPlayer,
                      self.currentVideo?.localFileURL == nil,
                      self.lastSettings.switchPlayerOnBufferTimeout
                else { return }
                guard !self.failedEmbed else {
                    self.googleVM?.reportPlaybackBlocked()
                    return
                }
                self.switchEngine(useTOS: true)
            }
            vm.onPreviousVideo = { [weak self] in
                self?.playPrevious()
            }
            vm.onNextVideo = { [weak self] in
                self?.playNext()
            }
            googleVM = vm
        }
    }

    private func loadWatchMetadata(for video: Video, api: InnerTubeAPI, settings: AppSettings) {
        detailsTask?.cancel()
        isLoadingDetails = true
        let chatController = LiveChatController(api: api)
        liveChat = chatController

        detailsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let details = try await api.fetchWatchDetails(videoId: video.id)
                guard !Task.isCancelled, self.currentVideo?.id == video.id else { return }
                self.watchDetails = details
                chatController.configure(
                    continuationToken: details.liveChatContinuationToken,
                    isReplay: details.isLiveChatReplay,
                    isLiveVideo: details.isLive || video.isLive
                )
            } catch {
                macCoordLog.debug("fetchWatchDetails failed: \(String(describing: error), privacy: .public)")
                chatController.configure(continuationToken: nil, isReplay: false, isLiveVideo: video.isLive)
            }
            self.isLoadingDetails = false

            if settings.showReturnDislikeEstimate {
                let votes = await api.fetchReturnYouTubeDislikes(videoId: video.id)
                guard !Task.isCancelled, self.currentVideo?.id == video.id else { return }
                self.returnDislikes = votes
            }
        }
    }

    private func tearDownEngines() {
        avSystemPiPController?.stopPictureInPicture()
        avSystemPiPController = nil
        avSystemPiPDelegate = nil
        isSystemPiPActive = false
        if let tosVM {
            tosVM.pause()
            tosVM.saveProgress()
            tosVM.cancel()
        }
        tosVM = nil
        if let googleVM {
            googleVM.stop()
        }
        googleVM = nil
        if let avVM {
            avVM.stop()
        }
        avVM = nil
    }
}

private final class MacSystemAVPiPDelegate: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {
    private let onStateChange: @Sendable (Bool) -> Void

    init(onStateChange: @escaping @Sendable (Bool) -> Void) {
        self.onStateChange = onStateChange
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onStateChange(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        onStateChange(false)
    }
}
#endif
