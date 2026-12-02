#if os(macOS)
import AppKit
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
    public private(set) var isPiPActive: Bool = false
    public private(set) var webViewReattachToken: Int = 0

    public private(set) var watchDetails: WatchDetails?
    public private(set) var isLoadingDetails: Bool = false
    public private(set) var returnDislikes: ReturnDislikeVotes?
    public private(set) var liveChat: LiveChatController?
    public private(set) var historyStack: [Video] = []
    public private(set) var queueVideos: [Video] = []

    var tosVM: TOSPlayerViewModel?
    var avVM: PlaybackViewModel?

    private var detailsTask: Task<Void, Never>?
    private var pipController: MacPiPWindowController?
    private var lastAPI: InnerTubeAPI?
    private var lastSettings: AppSettings = AppSettings()
    private var lastAuthToken: String?
    private var lastSAPISID: String?
    private var enteredNativeFullScreen: Bool = false
    @ObservationIgnored nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []

    public init() {
        let exitNote = NotificationCenter.default.addObserver(
            forName: Notification.Name("com.smarttube.macExitFullscreen"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.exitTrueFullscreen()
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
        windowObservers = [exitNote, fsExitNote]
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
        return avVM?.currentTime ?? 0
    }

    public var currentDuration: Double {
        if isUsingTOSPlayer {
            return tosVM?.duration ?? currentVideo?.duration ?? 0
        }
        return avVM?.duration ?? currentVideo?.duration ?? 0
    }

    public var isActivelyPlaying: Bool {
        if isUsingTOSPlayer {
            let state = tosVM?.playerState ?? .unstarted
            return state == .playing || state == .buffering
        }
        return avVM?.isPlaying == true
    }

    public var relatedVideos: [Video] {
        let raw = isUsingTOSPlayer ? (tosVM?.relatedVideos ?? []) : (avVM?.relatedVideos ?? [])
        return raw
    }

    public var chapters: [Chapter] {
        let vmChapters = isUsingTOSPlayer ? (tosVM?.chapters ?? []) : (avVM?.chapters ?? [])
        if !vmChapters.isEmpty { return vmChapters }
        return watchDetails?.chapters ?? []
    }

    public var commentsList: [Comment] {
        if isUsingTOSPlayer {
            return tosVM?.comments.comments ?? []
        }
        return avVM?.comments.comments ?? []
    }

    public var isLoadingComments: Bool {
        if isUsingTOSPlayer {
            return tosVM?.comments.isLoading == true
        }
        return avVM?.comments.isLoading == true
    }

    public var likeStatus: LikeStatus {
        if isUsingTOSPlayer {
            return tosVM?.likeStatus ?? .none
        }
        return avVM?.likeStatus ?? .none
    }

    public var sponsorSegments: [SponsorSegment] {
        if isUsingTOSPlayer {
            return tosVM?.sponsorSegments ?? []
        }
        return avVM?.sponsorSegments ?? []
    }

    public var hasPreviousVideo: Bool {
        !historyStack.isEmpty
    }

    public var hasNextVideo: Bool {
        !relatedVideos.isEmpty || !queueVideos.isEmpty
    }

    // MARK: - Open & Lifecycle

    public func open(
        video: Video,
        api: InnerTubeAPI,
        settings: AppSettings,
        authToken: String?,
        sapisid: String?,
        pushHistory: Bool = true
    ) {
        lastAPI = api
        lastSettings = settings
        lastAuthToken = authToken
        lastSAPISID = sapisid

        if currentVideo?.id == video.id, tosVM != nil || avVM != nil {
            if isPiPActive {
                closePiPWindowOnly()
            }
            presentation = .watchPage
            webViewReattachToken &+= 1
            return
        }

        if pushHistory, let previous = currentVideo, previous.id != video.id {
            historyStack.append(previous)
            if historyStack.count > 30 {
                historyStack.removeFirst()
            }
        }

        tearDownEngines()

        currentVideo = video
        watchDetails = nil
        returnDislikes = nil
        isFullWindowCinema = false
        isTheaterMode = settings.defaultTheaterMode
        presentation = .watchPage

        let useTOS = settings.useTOSPlayerOnMac
        startEngine(
            useTOS: useTOS,
            video: video,
            startTime: 0,
            api: api,
            settings: settings,
            authToken: authToken,
            sapisid: sapisid
        )
        loadWatchMetadata(for: video, api: api, settings: settings)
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

    /// Triggered when the TOS IFrame hits a fatal embed error (101/150/153).
    public func fallbackToStandardEngineIfNeeded() {
        guard isUsingTOSPlayer else { return }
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
        webViewReattachToken &+= 1
        applyCinemaWindowChrome(active: true)
        if let win = mainAppWindow(), !win.styleMask.contains(.fullScreen) {
            enteredNativeFullScreen = true
            win.toggleFullScreen(nil)
        }
    }

    public func exitTrueFullscreen() {
        guard isFullWindowCinema else { return }
        isFullWindowCinema = false
        webViewReattachToken &+= 1
        applyCinemaWindowChrome(active: false)
        if enteredNativeFullScreen, let win = mainAppWindow(), win.styleMask.contains(.fullScreen) {
            enteredNativeFullScreen = false
            win.toggleFullScreen(nil)
        } else {
            enteredNativeFullScreen = false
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
        presentation = .hidden
    }

    // MARK: - Picture-in-Picture (macOS Floating Panel)

    public func togglePiP() {
        guard currentVideo != nil else { return }
        if isPiPActive {
            closePiPWindowOnly()
            webViewReattachToken &+= 1
        } else {
            let controller = pipController ?? MacPiPWindowController(coordinator: self)
            pipController = controller
            isPiPActive = true
            webViewReattachToken &+= 1
            controller.show()
        }
    }

    func restoreFromPiPToWatchPage() {
        closePiPWindowOnly()
        presentation = .watchPage
        webViewReattachToken &+= 1
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func handlePiPWindowClosed() {
        guard isPiPActive else { return }
        isPiPActive = false
        pipController = nil
        webViewReattachToken &+= 1
    }

    private func closePiPWindowOnly() {
        isPiPActive = false
        pipController?.close()
        pipController = nil
    }

    // MARK: - Transport & Social Actions

    public func togglePlayPause() {
        if isUsingTOSPlayer, let tosVM {
            if isActivelyPlaying {
                tosVM.pause()
            } else {
                tosVM.play()
            }
        } else if let avVM {
            avVM.togglePlayPause()
        }
    }

    public func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        if isUsingTOSPlayer {
            tosVM?.seekTo(clamped)
        } else {
            avVM?.seek(to: clamped)
        }
    }

    public func seekRelative(_ delta: Double) {
        if isUsingTOSPlayer {
            tosVM?.seekRelative(delta)
        } else {
            avVM?.seekRelative(seconds: delta)
        }
    }

    public func setPlaybackSpeed(_ speed: Double) {
        if isUsingTOSPlayer {
            tosVM?.setPlaybackRate(speed)
        } else {
            avVM?.setPlaybackSpeed(speed)
        }
    }

    public func toggleLike() {
        if isUsingTOSPlayer {
            tosVM?.like()
        } else {
            avVM?.like()
        }
    }

    public func toggleDislike() {
        if isUsingTOSPlayer {
            tosVM?.dislike()
        } else {
            avVM?.dislike()
        }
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
            let vm = PlaybackViewModel(api: api, settings: settings)
            vm.updateSettings(settings)
            vm.updateAuthToken(authToken)
            vm.updateSAPISID(sapisid)
            vm.load(video: video)
            vm.setPlaybackSpeed(settings.playbackSpeed)
            vm.comments.load(videoId: video.id)
            if startTime > 1 {
                Task { @MainActor in
                    for _ in 0..<20 {
                        try? await Task.sleep(for: .milliseconds(250))
                        if vm.isPlaying || vm.duration > 0 {
                            vm.seek(to: startTime)
                            break
                        }
                    }
                }
            }
            avVM = vm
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
        if let tosVM {
            tosVM.pause()
            tosVM.saveProgress()
            tosVM.cancel()
        }
        tosVM = nil
        if let avVM {
            avVM.stop()
        }
        avVM = nil
    }
}
#endif
