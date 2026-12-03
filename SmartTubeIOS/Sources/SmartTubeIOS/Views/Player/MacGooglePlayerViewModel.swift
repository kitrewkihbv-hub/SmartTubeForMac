#if os(macOS)
import AppKit
import AVFoundation
import Foundation
import Observation
import SmartTubeIOSCore
import WebKit
import os

private let googlePlayerLog = Logger(subsystem: appSubsystem, category: "MacGooglePlayer")

// MARK: - MacGooglePlayerViewModel

/// Native hardware-accelerated macOS Google Player ViewModel.
///
/// Uses `AVPlayer` + `YTHLSProxyLoader` (`VisionOS` 1080p H.264 HLS & `YouTubeWebViewHLSExtractor`)
/// + `AndroidVR` 1080p/720p `AVMutableComposition` + direct progressive MP4 + local `file://` MP4,
/// paired with `MacGooglePlayerView` (a pixel-accurate Google Chrome HTML5 player overlay).
///
/// Eliminates all `WKWebView` `https://` -> `http://127.0.0.1` mixed-content stalls and opens
/// direct `https://rr*.googlevideo.com/...` streams in Chrome / Safari with zero loopback proxy hang.
@MainActor
@Observable
public final class MacGooglePlayerViewModel {

    // MARK: - Stream Quality Option

    public struct StreamQualityOption: Identifiable, Hashable, Sendable {
        public enum BackingSource: Sendable, Hashable {
            case localFile(URL)
            case hlsMaster(
                url: URL,
                userAgent: String,
                minHeight: Int?,
                maxHeight: Int?,
                requiresH264: Bool,
                nUnsolved: String?,
                nSolved: String?,
                poToken: String?
            )
            case hlsVariant(
                url: URL,
                userAgent: String,
                nUnsolved: String?,
                nSolved: String?,
                poToken: String?
            )
            case adaptiveComposition(videoURL: URL, audioURL: URL, userAgent: String)
            case progressiveMP4(url: URL, userAgent: String)
        }

        public let id: String
        public let label: String
        public let height: Int
        public let isOfflineLocal: Bool
        let backing: BackingSource

        public init(
            id: String,
            label: String,
            height: Int,
            isOfflineLocal: Bool = false,
            backing: BackingSource
        ) {
            self.id = id
            self.label = label
            self.height = height
            self.isOfflineLocal = isOfflineLocal
            self.backing = backing
        }
    }

    // MARK: - Observable State

    public let player: AVPlayer = {
        let p = AVPlayer()
        p.automaticallyWaitsToMinimizeStalling = true
        p.actionAtItemEnd = .none
        return p
    }()

    public let videoId: String
    public let video: Video
    let comments: CommentsController
    public let captions = CaptionsManager()

    public private(set) var isPlaying: Bool = false
    public private(set) var isLoading: Bool = true
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var bufferedTime: Double = 0
    public private(set) var actualVideoHeight: Int = 0
    public var volume: Float = 1.0 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if volume != clamped { volume = clamped }
            player.volume = clamped
            if clamped > 0 && isMuted {
                isMuted = false
            }
        }
    }
    public var isMuted: Bool = false {
        didSet {
            player.isMuted = isMuted
        }
    }
    public private(set) var errorMessage: String?

    public private(set) var qualityOptions: [StreamQualityOption] = []
    public private(set) var selectedQuality: StreamQualityOption?

    /// Honest live quality badge: when on ABR `Auto`, appends the actual decoded video height
    /// (`Auto · 1080p HD`); when locked to a specific tier (`1080p HD`), shows that locked tier.
    public var activeQualityDisplayLabel: String {
        guard let selected = selectedQuality else {
            if actualVideoHeight > 0 {
                return actualVideoHeight >= 720 ? "\(actualVideoHeight)p HD" : "\(actualVideoHeight)p"
            }
            return "Auto"
        }
        if selected.id.hasSuffix("-auto"), actualVideoHeight > 0 {
            let suffix = actualVideoHeight >= 720 ? "\(actualVideoHeight)p HD" : "\(actualVideoHeight)p"
            return "Auto (\(suffix))"
        }
        return selected.label
    }

    /// Direct HTTPS progressive MP4 stream URL (`https://rr*.googlevideo.com/videoplayback?...`)
    /// resolved from Android / AndroidVR / Web clients for instant playback in external browsers
    /// (Chrome / Safari) with zero `127.0.0.1` proxy.
    public private(set) var directBrowserStreamURL: URL?

    public private(set) var relatedVideos: [Video] = []
    public private(set) var chapters: [Chapter] = []
    public private(set) var likeStatus: LikeStatus = .none
    public private(set) var sponsorSegments: [SponsorSegment] = []
    public var currentToastSegment: SponsorSegment?
    public private(set) var recentAutoSkip: SponsorSegment?

    public var playbackSpeed: Double {
        settings.playbackSpeed
    }

    // MARK: - Callbacks

    public var onToggleFullscreen: (() -> Void)?
    public var onTogglePiP: (() -> Void)?
    public var onRequestDownload: (() -> Void)?
    public var onOpenInChrome: (() -> Void)?
    public var onVideoEnded: (() -> Void)?
    public var onUnplayableFallbackToTOS: (() -> Void)?

    // MARK: - Private State

    private let api: InnerTubeAPI
    private var settings: AppSettings
    private let sponsorService = SponsorBlockService()
    private var skippedSegmentIDs: Set<UUID> = []
    private var undoSkipTargetTime: Double?

    @ObservationIgnored private var activeProxyLoader: YTHLSProxyLoader?
    @ObservationIgnored private var activeWebViewCookies: [HTTPCookie] = []
    @ObservationIgnored nonisolated(unsafe) private var loadTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var qualitySwitchTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var metadataTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var endObserverTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var timeObserverToken: Any?
    @ObservationIgnored nonisolated(unsafe) private var rateObservation: NSKeyValueObservation?
    @ObservationIgnored nonisolated(unsafe) private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private var isStopped: Bool = false

    // MARK: - Init

    public init(
        video: Video,
        startTime: Double = 0,
        api: InnerTubeAPI,
        settings: AppSettings = AppSettings()
    ) {
        self.video = video
        self.videoId = video.id
        self.api = api
        self.settings = settings
        self.comments = CommentsController(api: api)
        self.duration = video.duration ?? 0

        setupPlayerObservers()
        startLoading(video: video, initialSeek: startTime)
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        rateObservation?.invalidate()
        timeControlObservation?.invalidate()
        loadTask?.cancel()
        qualitySwitchTask?.cancel()
        metadataTask?.cancel()
        endObserverTask?.cancel()
    }

    // MARK: - Controls API

    public func updateSettings(_ updated: AppSettings) {
        let speedChanged = updated.playbackSpeed != settings.playbackSpeed
        settings = updated
        if speedChanged && isPlaying {
            player.rate = Float(updated.playbackSpeed)
        }
    }

    public func play() {
        guard player.currentItem != nil else { return }
        player.playImmediately(atRate: Float(settings.playbackSpeed))
        isPlaying = true
    }

    public func pause() {
        player.pause()
        isPlaying = false
        saveProgressSnapshot()
    }

    public func togglePlayPause() {
        if isPlaying || player.rate > 0 {
            pause()
        } else {
            // If playback had reached the end, restart from 0
            if duration > 0 && currentTime >= duration - 0.4 {
                seek(to: 0)
            }
            play()
        }
    }

    public func seek(to seconds: Double) {
        let maxDur = duration > 0 ? duration : max(seconds, 0)
        let clamped = max(0, min(seconds, maxDur > 0 ? maxDur : seconds))
        currentTime = clamped
        captions.updateCaptionCue(for: clamped)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                MacNowPlayingManager.shared.publishNowPlaying(force: true)
            }
        }
    }

    public func seekRelative(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    public func setPlaybackSpeed(_ speed: Double) {
        let clamped = min(max(speed, 0.25), 3.0)
        settings.playbackSpeed = clamped
        if isPlaying {
            player.rate = Float(clamped)
        }
        MacNowPlayingManager.shared.publishNowPlaying(force: true)
    }

    public func selectCaption(_ track: CaptionTrack?) {
        captions.selectCaption(track, currentTime: currentTime)
        settings.preferredCaptionLanguage = track?.languageCode
    }

    public func toggleQuickCaptions() {
        if captions.selectedCaption != nil {
            captions.selectCaption(nil, currentTime: currentTime)
            return
        }
        guard !captions.availableCaptions.isEmpty else { return }
        if let pref = settings.preferredCaptionLanguage,
            let match = captions.availableCaptions.first(where: {
                $0.languageCode == pref || $0.languageCode.hasPrefix(pref.components(separatedBy: "-").first ?? pref)
            })
        {
            captions.selectCaption(match, currentTime: currentTime)
            return
        }
        if let english = captions.availableCaptions.first(where: { $0.languageCode.hasPrefix("en") && !$0.isAutoGenerated })
            ?? captions.availableCaptions.first(where: { $0.languageCode.hasPrefix("en") })
        {
            captions.selectCaption(english, currentTime: currentTime)
            return
        }
        captions.selectCaption(captions.availableCaptions[0], currentTime: currentTime)
    }

    private func ingestCaptionTracks(_ tracks: [CaptionTrack]) {
        guard !tracks.isEmpty else { return }
        if captions.availableCaptions.count < tracks.count {
            captions.availableCaptions = tracks
            if captions.selectedCaption == nil,
                let pref = settings.preferredCaptionLanguage,
                !pref.isEmpty
            {
                let base = pref.components(separatedBy: "-").first ?? pref
                if let match = tracks.first(where: { $0.languageCode == pref })
                    ?? tracks.first(where: { $0.languageCode.hasPrefix(base) })
                {
                    captions.selectCaption(match, currentTime: currentTime)
                }
            }
        }
    }

    public func selectQuality(_ option: StreamQualityOption) {
        guard selectedQuality?.id != option.id else { return }
        let resumeTime = currentTime
        let shouldPlay = isPlaying || player.rate > 0
        selectedQuality = option
        isLoading = true

        qualitySwitchTask?.cancel()
        qualitySwitchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.mountStreamOption(
                option,
                initialSeek: resumeTime,
                autoPlay: shouldPlay,
                timeoutSeconds: 9.0
            )
            if !ok && !Task.isCancelled {
                self.isLoading = false
            }
        }
    }

    public func undoAutoSkip() {
        guard let target = undoSkipTargetTime else { return }
        recentAutoSkip = nil
        undoSkipTargetTime = nil
        seek(to: target)
    }

    public func like() {
        let next: LikeStatus = (likeStatus == .like) ? .none : .like
        likeStatus = next
        let vid = video.id
        let api = self.api
        Task {
            if next == .like {
                try? await api.like(videoId: vid)
            } else {
                try? await api.removeLike(videoId: vid)
            }
        }
    }

    public func dislike() {
        let next: LikeStatus = (likeStatus == .dislike) ? .none : .dislike
        likeStatus = next
        let vid = video.id
        let api = self.api
        Task {
            if next == .dislike {
                try? await api.dislike(videoId: vid)
            } else {
                try? await api.removeLike(videoId: vid)
            }
        }
    }

    /// Opens a directly playable stream URL in Google Chrome (if installed) or the default browser
    /// (Safari) WITHOUT routing remote YouTube streams through `127.0.0.1`.
    @discardableResult
    public func openCurrentStreamInGoogleChrome() -> Bool {
        pause()

        // 1. Offline downloaded file on disk:
        if let localURL = resolvedLocalFileURL(for: video) {
            if Self.installedGoogleChromeAppURL() != nil {
                return Self.openURLPreferringGoogleChrome(localURL)
            }
            if let localHTTP = MacLocalStreamServer.shared.registerLocalFile(localURL) {
                return NSWorkspace.shared.open(localHTTP)
            }
            return NSWorkspace.shared.open(localURL)
        }

        // 2. Direct HTTPS progressive MP4 stream (`https://rr*.googlevideo.com/videoplayback?...`)
        //    Works natively in both Google Chrome AND Safari with zero loopback proxy!
        if let directURL = directBrowserStreamURL {
            return Self.openURLPreferringGoogleChrome(directURL)
        }

        // 3. If user clicked before initial resolution finished, resolve direct progressive MP4 async
        let vid = video.id
        let api = self.api
        let resumeSec = max(0, Int(currentTime.rounded()))
        Task { @MainActor in
            if let fastURL = await Self.resolveDirectBrowserMP4URL(videoId: vid, api: api) {
                self.directBrowserStreamURL = fastURL
                _ = Self.openURLPreferringGoogleChrome(fastURL)
            } else {
                let watchStr = resumeSec > 2
                    ? "https://www.youtube.com/watch?v=\(vid)&t=\(resumeSec)s"
                    : "https://www.youtube.com/watch?v=\(vid)"
                if let watchURL = URL(string: watchStr) {
                    _ = Self.openURLPreferringGoogleChrome(watchURL)
                }
            }
        }
        return true
    }

    public static func installedGoogleChromeAppURL() -> URL? {
        let chromePaths = [
            "/Applications/Google Chrome.app",
            NSHomeDirectory() + "/Applications/Google Chrome.app",
        ]
        for path in chromePaths where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    @discardableResult
    public static func openURLPreferringGoogleChrome(_ url: URL) -> Bool {
        if let chromeAppURL = installedGoogleChromeAppURL() {
            NSWorkspace.shared.open(
                [url],
                withApplicationAt: chromeAppURL,
                configuration: NSWorkspace.OpenConfiguration()
            )
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    /// Resolves a direct HTTPS progressive MP4 URL (`https://rr*.googlevideo.com/...`) suitable for
    /// immediate playback in Google Chrome or Safari without any `127.0.0.1` proxy.
    public static func resolveDirectBrowserMP4URL(videoId: String, api: InnerTubeAPI) async -> URL? {
        let infos: [PlayerInfo] = await withTaskGroup(of: (Int, PlayerInfo)?.self) { group in
            group.addTask {
                guard let i = try? await api.fetchPlayerInfoForDownload(videoId: videoId) else { return nil }
                return (0, i)
            }
            group.addTask {
                guard let i = try? await api.fetchPlayerInfoAndroid(videoId: videoId) else { return nil }
                return (1, i)
            }
            group.addTask {
                guard let i = try? await api.fetchPlayerInfoAndroidVR(videoId: videoId) else { return nil }
                return (2, i)
            }
            var out: [(Int, PlayerInfo)] = []
            for await res in group {
                if let res { out.append(res) }
            }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }

        for info in infos {
            if let best = bestDirectMuxedMP4URL(from: info) {
                return best
            }
        }
        return nil
    }

    public func stop() {
        guard !isStopped else { return }
        isStopped = true
        saveProgressSnapshot()
        loadTask?.cancel()
        loadTask = nil
        qualitySwitchTask?.cancel()
        qualitySwitchTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        endObserverTask?.cancel()
        endObserverTask = nil
        captions.cancel()
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        rateObservation?.invalidate()
        rateObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        activeProxyLoader = nil
    }

    private func saveProgressSnapshot() {
        guard currentTime > 2, duration > 0 else { return }
        let vid = video.id
        let pos = currentTime
        let dur = duration
        Task {
            await VideoStateStore.shared.save(videoId: vid, position: pos, duration: dur)
        }
    }

    // MARK: - Observer Wiring

    private func setupPlayerObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isStopped else { return }
                let secs = time.seconds
                if secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                    self.captions.updateCaptionCue(for: secs)
                    self.evaluateSponsorBlock(at: secs)
                }
                if let item = self.player.currentItem {
                    let dur = item.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.duration = dur
                    }
                    let ph = Int(round(item.presentationSize.height))
                    if ph > 0 && ph != self.actualVideoHeight {
                        self.actualVideoHeight = ph
                    }
                    if let firstRange = item.loadedTimeRanges.first?.timeRangeValue {
                        let bufEnd = CMTimeGetSeconds(firstRange.start) + CMTimeGetSeconds(firstRange.duration)
                        if bufEnd.isFinite && bufEnd >= 0 {
                            self.bufferedTime = bufEnd
                        }
                    }
                }
                MacNowPlayingManager.shared.publishNowPlaying()
            }
        }

        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            let currentRate = player.rate
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                self.isPlaying = currentRate > 0
                MacNowPlayingManager.shared.publishNowPlaying(force: true)
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                switch status {
                case .playing:
                    self.isPlaying = true
                    self.isLoading = false
                case .paused:
                    if self.player.currentItem?.status == .readyToPlay {
                        self.isLoading = false
                    }
                case .waitingToPlayAtSpecifiedRate:
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    private func attachItemEndObserver(to item: AVPlayerItem) {
        endObserverTask?.cancel()
        endObserverTask = Task { @MainActor [weak self] in
            let notifications = NotificationCenter.default.notifications(
                named: AVPlayerItem.didPlayToEndTimeNotification,
                object: item
            )
            for await _ in notifications {
                guard let self, !Task.isCancelled, !self.isStopped else { return }
                if self.settings.loopEnabled {
                    self.seek(to: 0)
                    self.play()
                } else {
                    self.isPlaying = false
                    self.onVideoEnded?()
                }
            }
        }
    }

    // MARK: - Stream Resolution Pipeline

    private func resolvedLocalFileURL(for video: Video) -> URL? {
        #if ENABLE_DOWNLOADS
        let candidate = video.localFileURL ?? DownloadStore.shared.existingFileURL(for: video.id)
        #else
        let candidate = video.localFileURL
        #endif
        guard let url = candidate, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    private func startLoading(video: Video, initialSeek: Double) {
        isLoading = true
        errorMessage = nil
        duration = video.duration ?? 0

        if settings.historyState == .enabled {
            LocalWatchHistoryStore.shared.record(video)
        }

        // 1. Instant < 10ms Offline Downloaded MP4 Fast-Path (`file://` directly in AVPlayer!)
        if let localURL = resolvedLocalFileURL(for: video) {
            let localOpt = StreamQualityOption(
                id: "offline-local-mp4",
                label: "Downloaded MP4",
                height: 1080,
                isOfflineLocal: true,
                backing: .localFile(localURL)
            )
            qualityOptions = [localOpt]
            selectedQuality = localOpt
            loadTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let resumePos: Double
                if initialSeek > 0.5 {
                    resumePos = initialSeek
                } else {
                    resumePos = await VideoStateStore.shared.state(for: video.id)?.position ?? 0
                }
                let ok = await self.mountStreamOption(
                    localOpt,
                    initialSeek: resumePos,
                    autoPlay: true,
                    timeoutSeconds: 6.0
                )
                if !ok && !Task.isCancelled {
                    self.isLoading = false
                    self.errorMessage = "Could not open downloaded MP4 file."
                }
            }
            loadAuxiliaryMetadata(videoId: video.id, isOffline: true)
            return
        }

        // 2. Online Multi-Client Native AVPlayer Pipeline
        loadAuxiliaryMetadata(videoId: video.id, isOffline: false)

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }

            let savedPos: Double
            if initialSeek > 0.5 {
                savedPos = initialSeek
            } else {
                savedPos = await VideoStateStore.shared.state(for: video.id)?.position ?? 0
            }

            // Start WKWebView spc= HLS extraction concurrently in background as a safety net for
            // rare rqh=1-locked videos — cancelled immediately if VisionOS / AndroidVR succeeds!
            let vid = video.id
            let wkHLSTask = Task { @MainActor () -> (URL, (unsolved: String, solved: String)?, String?, [HTTPCookie])? in
                guard let url = await YouTubeWebViewHLSExtractor.shared.priorityExtract(videoId: vid) else {
                    return nil
                }
                let solver = YouTubeWebViewHLSExtractor.shared.extractedNSolver
                let pot = YouTubeWebViewHLSExtractor.shared.extractedPoToken
                let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
                return (url, solver, pot, cookies)
            }
            defer { wkHLSTask.cancel() }

            // Fetch fast JS-less InnerTube clients in parallel (~300–500 ms)
            let api = self.api
            async let visionFetch = try? api.fetchPlayerInfoVisionOS(videoId: vid)
            async let vrFetch = try? api.fetchPlayerInfoAndroidVR(videoId: vid)
            async let androidFetch = try? api.fetchPlayerInfoAndroid(videoId: vid)
            async let downloadWebFetch = try? api.fetchPlayerInfoForDownload(videoId: vid)
            async let tvEmbedFetch = try? api.fetchPlayerInfoTVEmbedded(videoId: vid)

            let visionInfo = await visionFetch
            let vrInfo = await vrFetch
            let androidInfo = await androidFetch
            let downloadWebInfo = await downloadWebFetch
            let tvEmbedInfo = await tvEmbedFetch
            guard !Task.isCancelled, !self.isStopped else { return }

            // Populate metadata duration/captions early if available
            let metaDuration = visionInfo?.video.duration
                ?? vrInfo?.video.duration
                ?? androidInfo?.video.duration
                ?? downloadWebInfo?.video.duration
            if let d = metaDuration, d > 0, self.duration <= 0 {
                self.duration = d
            }

            // Record direct progressive HTTPS MP4 URL for external Chrome / Safari ("Open in Chrome")
            for candidateInfo in [downloadWebInfo, androidInfo, vrInfo, visionInfo].compactMap({ $0 }) {
                if let directURL = Self.bestDirectMuxedMP4URL(from: candidateInfo) {
                    self.directBrowserStreamURL = directURL
                    break
                }
            }

            // Populate subtitles / closed-caption tracks from the richest PlayerInfo response
            if let bestCaptionSource = [visionInfo, vrInfo, downloadWebInfo, tvEmbedInfo, androidInfo]
                .compactMap({ $0 })
                .max(by: { $0.captionTracks.count < $1.captionTracks.count }),
                !bestCaptionSource.captionTracks.isEmpty
            {
                self.ingestCaptionTracks(bestCaptionSource.captionTracks)
            }

            let preferredCap = self.settings.preferredQuality.maxHeight ?? 1080
            let userExplicitlyChoseAuto = (self.settings.preferredQuality == .auto)

            // --- Candidate Family 1: VisionOS H.264 HLS (Token-free locked 1080p/720p HD, < 0.5s startup!) ---
            if let visionHLS = visionInfo?.hlsURL {
                let visionOptions = await Self.buildHLSQualityLadder(
                    idPrefix: "visionos",
                    masterURL: visionHLS,
                    userAgent: InnerTubeClients.VisionOS.userAgent,
                    maxHeight: 1080,
                    requiresH264: true,
                    nSolver: nil,
                    poToken: nil
                )
                if await self.mountLadderWithFallback(
                    options: visionOptions,
                    preferredMaxHeight: preferredCap,
                    preferLockedHD: true,
                    initialSeek: savedPos,
                    timeoutSeconds: 7.5,
                    logLabel: "VisionOS HLS"
                ) {
                    wkHLSTask.cancel()
                    return
                }
            }
            guard !Task.isCancelled, !self.isStopped else { return }

            // --- Candidate Family 2: TVEmbedded HLS (for age-gated / embed-friendly videos) ---
            if let tvHLS = tvEmbedInfo?.hlsURL {
                let tvOptions = await Self.buildHLSQualityLadder(
                    idPrefix: "tvembed",
                    masterURL: tvHLS,
                    userAgent: InnerTubeClients.Web.userAgent,
                    maxHeight: 1080,
                    requiresH264: true,
                    nSolver: nil,
                    poToken: nil
                )
                if await self.mountLadderWithFallback(
                    options: tvOptions,
                    preferredMaxHeight: preferredCap,
                    preferLockedHD: !userExplicitlyChoseAuto || tvOptions.count > 1,
                    initialSeek: savedPos,
                    timeoutSeconds: 6.5,
                    logLabel: "TVEmbedded HLS"
                ) {
                    wkHLSTask.cancel()
                    return
                }
            }
            guard !Task.isCancelled, !self.isStopped else { return }

            // --- Candidate Family 3: AndroidVR Adaptive 1080p/720p H.264 + M4A Composition ---
            if let vrInfo {
                let vrOptions = Self.buildAdaptiveAndMuxedOptions(
                    from: vrInfo,
                    idPrefix: "androidvr",
                    userAgent: InnerTubeClients.AndroidVR.userAgent
                )
                if await self.mountLadderWithFallback(
                    options: vrOptions,
                    preferredMaxHeight: preferredCap,
                    preferLockedHD: true,
                    initialSeek: savedPos,
                    timeoutSeconds: 7.5,
                    logLabel: "AndroidVR"
                ) {
                    wkHLSTask.cancel()
                    return
                }
            }
            guard !Task.isCancelled, !self.isStopped else { return }

            // --- Candidate Family 4: Direct Progressive Muxed MP4 (Android / DownloadWeb / VR) ---
            var progressiveOptions: [StreamQualityOption] = []
            for (prefix, ua, infoOpt) in [
                ("android", InnerTubeClients.Android.userAgent, androidInfo),
                ("web", InnerTubeClients.Web.userAgent, downloadWebInfo),
                ("vr-mux", InnerTubeClients.AndroidVR.userAgent, vrInfo),
            ] {
                guard let info = infoOpt, let muxURL = Self.bestDirectMuxedMP4URL(from: info) else { continue }
                let h = info.formats.first(where: { $0.mimeType.contains(", ") && $0.url != nil })?.height ?? 360
                progressiveOptions.append(
                    StreamQualityOption(
                        id: "\(prefix)-mux-\(h)",
                        label: h >= 720 ? "\(h)p HD" : "\(max(360, h))p",
                        height: max(360, h),
                        backing: .progressiveMP4(url: muxURL, userAgent: ua)
                    )
                )
            }
            for prog in progressiveOptions {
                guard !Task.isCancelled, !self.isStopped else { return }
                self.qualityOptions = [prog]
                self.selectedQuality = prog
                if await self.mountStreamOption(prog, initialSeek: savedPos, autoPlay: true, timeoutSeconds: 6.5) {
                    googlePlayerLog.notice("✅ Playing via Progressive MP4 (\(prog.label, privacy: .public))")
                    wkHLSTask.cancel()
                    return
                }
            }

            // --- Candidate Family 5: WKWebView spc=-Authenticated HLS + nSolver + poToken ---
            if let (wkMasterURL, solver, pot, cookies) = await wkHLSTask.value,
                !Task.isCancelled, !self.isStopped
            {
                self.activeWebViewCookies = cookies
                let safariUA =
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
                let wkOptions = await Self.buildHLSQualityLadder(
                    idPrefix: "wkhls",
                    masterURL: wkMasterURL,
                    userAgent: safariUA,
                    maxHeight: 1080,
                    requiresH264: false,
                    nSolver: solver,
                    poToken: pot
                )
                if await self.mountLadderWithFallback(
                    options: wkOptions,
                    preferredMaxHeight: preferredCap,
                    preferLockedHD: true,
                    initialSeek: savedPos,
                    timeoutSeconds: 9.0,
                    logLabel: "WKWebView spc= HLS"
                ) {
                    return
                }
            }

            guard !Task.isCancelled, !self.isStopped else { return }
            googlePlayerLog.warning("All native streams failed for \(vid, privacy: .public); falling back to YouTube embed")
            self.isLoading = false
            self.errorMessage = "Switching to YouTube compatibility player…"
            self.onUnplayableFallbackToTOS?()
        }
    }

    // MARK: - Mounting Stream Options onto AVPlayer

    /// Attempts the preferred locked HD tier first (e.g. `1080p HD`), and if that single tier fails
    /// to become ready, steps cleanly to the next candidate in `options` (e.g. `720p HD` -> `Auto`).
    private func mountLadderWithFallback(
        options: [StreamQualityOption],
        preferredMaxHeight: Int,
        preferLockedHD: Bool,
        initialSeek: Double,
        timeoutSeconds: Double,
        logLabel: String
    ) async -> Bool {
        guard !options.isEmpty else { return false }
        let ordered = Self.orderedCandidates(
            from: options,
            preferredMaxHeight: preferredMaxHeight,
            preferLockedHD: preferLockedHD
        )
        self.qualityOptions = options
        for candidate in ordered.prefix(2) {
            guard !Task.isCancelled, !self.isStopped else { return false }
            self.selectedQuality = candidate
            if await self.mountStreamOption(
                candidate,
                initialSeek: initialSeek,
                autoPlay: true,
                timeoutSeconds: timeoutSeconds
            ) {
                googlePlayerLog.notice("✅ Playing via \(logLabel, privacy: .public) (\(candidate.label, privacy: .public))")
                return true
            }
        }
        return false
    }

    private func mountStreamOption(
        _ option: StreamQualityOption,
        initialSeek: Double,
        autoPlay: Bool,
        timeoutSeconds: Double
    ) async -> Bool {
        guard !isStopped, !Task.isCancelled else { return false }

        let item: AVPlayerItem
        switch option.backing {
        case .localFile(let fileURL):
            activeProxyLoader = nil
            item = AVPlayerItem(url: fileURL)

        case .hlsMaster(let masterURL, let ua, let minH, let maxH, let requiresH264, let nUnsolved, let nSolved, let poToken):
            guard let proxyURL = masterURL.proxyURL else { return false }
            let solver: (unsolved: String, solved: String)? = {
                if let u = nUnsolved, let s = nSolved { return (u, s) }
                return nil
            }()
            let loader = YTHLSProxyLoader(
                ua: ua,
                nSolver: solver,
                webViewCookies: activeWebViewCookies,
                selectedLanguageContentID: nil,
                poToken: poToken,
                minimumVideoHeight: minH,
                maximumVideoHeight: maxH,
                requiredVideoCodec: requiresH264 ? "avc1" : nil
            )
            activeProxyLoader = loader
            let asset = AVURLAsset(url: proxyURL)
            asset.resourceLoader.setDelegate(loader, queue: DispatchQueue.global(qos: .userInitiated))
            item = AVPlayerItem(asset: asset)
            if let capH = maxH {
                item.preferredMaximumResolution = CGSize(width: CGFloat(capH) * 4, height: CGFloat(capH))
            }

        case .hlsVariant(let variantURL, let ua, let nUnsolved, let nSolved, let poToken):
            guard let proxyURL = variantURL.proxyURL else { return false }
            let solver: (unsolved: String, solved: String)? = {
                if let u = nUnsolved, let s = nSolved { return (u, s) }
                return nil
            }()
            let loader = YTHLSProxyLoader(
                ua: ua,
                nSolver: solver,
                webViewCookies: activeWebViewCookies,
                selectedLanguageContentID: nil,
                poToken: poToken
            )
            activeProxyLoader = loader
            let asset = AVURLAsset(url: proxyURL)
            asset.resourceLoader.setDelegate(loader, queue: DispatchQueue.global(qos: .userInitiated))
            item = AVPlayerItem(asset: asset)

        case .adaptiveComposition(let videoURL, let audioURL, let ua):
            activeProxyLoader = nil
            guard let compItem = await Self.buildAdaptiveCompositionItem(
                videoURL: videoURL,
                audioURL: audioURL,
                userAgent: ua,
                timeoutSeconds: min(6.0, timeoutSeconds)
            ) else {
                return false
            }
            item = compItem

        case .progressiveMP4(let mp4URL, let ua):
            activeProxyLoader = nil
            let headers: [String: String] = [
                "User-Agent": ua,
                "Origin": "https://www.youtube.com",
                "Referer": "https://www.youtube.com/",
            ]
            let asset = AVURLAsset(
                url: mp4URL,
                options: ["AVURLAssetHTTPHeaderFieldsKey": headers]
            )
            item = AVPlayerItem(asset: asset)
        }

        guard !isStopped, !Task.isCancelled else { return false }
        item.audioTimePitchAlgorithm = .spectral
        item.preferredForwardBufferDuration = 1.0

        attachItemEndObserver(to: item)
        player.replaceCurrentItem(with: item)
        player.volume = volume
        player.isMuted = isMuted

        let becameReady = await Self.awaitItemReady(item: item, timeoutSeconds: timeoutSeconds)
        guard becameReady, !isStopped, !Task.isCancelled else {
            return false
        }

        let itemDur = item.duration.seconds
        if itemDur.isFinite && itemDur > 0 {
            duration = itemDur
        }
        if initialSeek > 0.4 {
            let target = CMTime(seconds: initialSeek, preferredTimescale: 600)
            await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = initialSeek
        }
        isLoading = false
        errorMessage = nil
        let ph = Int(round(item.presentationSize.height))
        if ph > 0 {
            actualVideoHeight = ph
        }
        if autoPlay {
            player.playImmediately(atRate: Float(settings.playbackSpeed))
            isPlaying = true
        }
        MacNowPlayingManager.shared.publishNowPlaying(force: true)
        Task { [weak item] in
            try? await Task.sleep(for: .seconds(4))
            item?.preferredForwardBufferDuration = 0
        }
        return true
    }

    private static func awaitItemReady(item: AVPlayerItem, timeoutSeconds: Double) async -> Bool {
        if item.status == .readyToPlay { return true }
        if item.status == .failed { return false }
        let stream = item.statusStream

        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await status in stream {
                    switch status {
                    case .readyToPlay:
                        return true
                    case .failed:
                        return false
                    case .unknown:
                        continue
                    @unknown default:
                        continue
                    }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(1.0, timeoutSeconds) * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private struct SendableItemBox: @unchecked Sendable {
        let item: AVPlayerItem
    }

    private static func buildAdaptiveCompositionItem(
        videoURL: URL,
        audioURL: URL,
        userAgent: String,
        timeoutSeconds: Double
    ) async -> AVPlayerItem? {
        let cleanVidURL = stripALRParameter(videoURL)
        let cleanAudURL = stripALRParameter(audioURL)

        let boxed: SendableItemBox? = await withTaskGroup(of: SendableItemBox?.self) { group in
            group.addTask {
                let headers: [String: String] = [
                    "User-Agent": userAgent,
                    "Origin": "https://www.youtube.com",
                    "Referer": "https://www.youtube.com/",
                ]
                let opts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": headers]
                let vAsset = AVURLAsset(url: cleanVidURL, options: opts)
                let aAsset = AVURLAsset(url: cleanAudURL, options: opts)

                guard let vTracks = try? await vAsset.loadTracks(withMediaType: .video),
                    let vTrack = vTracks.first,
                    let aTracks = try? await aAsset.loadTracks(withMediaType: .audio),
                    let aTrack = aTracks.first,
                    let vDur = try? await vAsset.load(.duration),
                    let aDur = try? await aAsset.load(.duration)
                else {
                    return nil
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ),
                    let compAudio = composition.addMutableTrack(
                        withMediaType: .audio,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                    )
                else {
                    return nil
                }

                let effectiveDuration = CMTimeMinimum(vDur, aDur)
                let insertDur = (effectiveDuration.isNumeric && effectiveDuration.seconds > 0) ? effectiveDuration : vDur
                do {
                    try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: insertDur), of: vTrack, at: .zero)
                    try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: insertDur), of: aTrack, at: .zero)
                } catch {
                    return nil
                }
                return SendableItemBox(item: AVPlayerItem(asset: composition))
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(1.5, timeoutSeconds) * 1_000_000_000))
                return nil
            }
            let res = await group.next() ?? nil
            group.cancelAll()
            return res
        }

        return boxed?.item
    }

    // MARK: - Option Builders

    private static func buildHLSQualityLadder(
        idPrefix: String,
        masterURL: URL,
        userAgent: String,
        maxHeight: Int?,
        requiresH264: Bool,
        nSolver: (unsolved: String, solved: String)?,
        poToken: String?
    ) async -> [StreamQualityOption] {
        var req = URLRequest(url: masterURL, timeoutInterval: 5.5)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")

        var parsedVariants: [Int: URL] = [:]
        if let (data, resp) = try? await URLSession.shared.data(for: req),
            let http = resp as? HTTPURLResponse,
            http.statusCode == 200,
            let rawText = String(data: data, encoding: .utf8)
        {
            let filteredText: String
            if requiresH264 {
                filteredText = filterHLSMasterManifest(
                    rawText,
                    maximumHeight: maxHeight ?? 1080,
                    requiredVideoCodec: "avc1"
                )
            } else {
                filteredText = rawText
            }
            let variants = parseHLSMasterManifest(filteredText, baseURL: masterURL)
            if let cap = maxHeight {
                parsedVariants = variants.filter { $0.key <= cap }
            } else {
                parsedVariants = variants
            }
        }

        var options: [StreamQualityOption] = []
        let sortedHeights = parsedVariants.keys.sorted(by: >)
        let topH = sortedHeights.first ?? (maxHeight ?? 1080)

        // Explicit locked resolutions FIRST (minHeight == h && maxHeight == h guarantees AVPlayer
        // stays locked at e.g. 1080p HD and NEVER drops down to 480p while keeping #EXT-X-MEDIA audio!)
        for h in sortedHeights {
            let lbl = h >= 720 ? "\(h)p HD" : "\(h)p"
            options.append(
                StreamQualityOption(
                    id: "\(idPrefix)-\(h)p",
                    label: lbl,
                    height: h,
                    backing: .hlsMaster(
                        url: masterURL,
                        userAgent: userAgent,
                        minHeight: h,
                        maxHeight: h,
                        requiresH264: requiresH264,
                        nUnsolved: nSolver?.unsolved,
                        nSolved: nSolver?.solved,
                        poToken: poToken
                    )
                )
            )
        }

        // Master ABR Auto option (preserves full multi-tier ABR if user explicitly wants Auto)
        options.append(
            StreamQualityOption(
                id: "\(idPrefix)-auto",
                label: "Auto",
                height: topH,
                backing: .hlsMaster(
                    url: masterURL,
                    userAgent: userAgent,
                    minHeight: nil,
                    maxHeight: maxHeight,
                    requiresH264: requiresH264,
                    nUnsolved: nSolver?.unsolved,
                    nSolved: nSolver?.solved,
                    poToken: poToken
                )
            )
        )
        return options
    }

    private static func buildAdaptiveAndMuxedOptions(
        from info: PlayerInfo,
        idPrefix: String,
        userAgent: String
    ) -> [StreamQualityOption] {
        guard !info.containsSabrFormats else { return [] }
        var options: [StreamQualityOption] = []
        var seenHeights = Set<Int>()

        if let bestAudio = info.formats
            .filter({ $0.mimeType.hasPrefix("audio/mp4") && $0.url != nil })
            .sorted(by: { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) })
            .first?.url
        {
            let h264Videos = info.formats
                .filter {
                    $0.mimeType.hasPrefix("video/mp4")
                        && !$0.mimeType.contains(", ")
                        && $0.mimeType.contains("avc1")
                        && $0.height >= 240
                        && $0.height <= 1080
                        && $0.url != nil
                }
                .sorted { ($0.height, $0.bitrate ?? 0) > ($1.height, $1.bitrate ?? 0) }

            for fmt in h264Videos where !seenHeights.contains(fmt.height) {
                guard let vURL = fmt.url else { continue }
                seenHeights.insert(fmt.height)
                let lbl = fmt.height >= 720 ? "\(fmt.height)p HD" : "\(fmt.height)p"
                options.append(
                    StreamQualityOption(
                        id: "\(idPrefix)-adaptive-\(fmt.height)p",
                        label: lbl,
                        height: fmt.height,
                        backing: .adaptiveComposition(videoURL: vURL, audioURL: bestAudio, userAgent: userAgent)
                    )
                )
            }
        }

        if let muxURL = bestDirectMuxedMP4URL(from: info) {
            let muxH = info.formats.first(where: { $0.mimeType.contains(", ") && $0.url != nil })?.height ?? 360
            if !seenHeights.contains(muxH) {
                options.append(
                    StreamQualityOption(
                        id: "\(idPrefix)-muxed-\(muxH)p",
                        label: "\(max(360, muxH))p",
                        height: max(360, muxH),
                        backing: .progressiveMP4(url: muxURL, userAgent: userAgent)
                    )
                )
            }
        }

        return options
    }

    private static func orderedCandidates(
        from options: [StreamQualityOption],
        preferredMaxHeight: Int,
        preferLockedHD: Bool
    ) -> [StreamQualityOption] {
        guard !options.isEmpty else { return [] }
        let locked = options
            .filter { !$0.id.hasSuffix("-auto") }
            .sorted { $0.height > $1.height }
        let autoOpt = options.first(where: { $0.id.hasSuffix("-auto") })

        var ordered: [StreamQualityOption] = []
        if preferLockedHD && !locked.isEmpty {
            let withinCap = locked.filter { $0.height <= preferredMaxHeight }
            ordered.append(contentsOf: withinCap)
            if let autoOpt {
                ordered.append(autoOpt)
            }
            let remaining = locked.filter { $0.height > preferredMaxHeight }
            ordered.append(contentsOf: remaining)
        } else {
            if let autoOpt {
                ordered.append(autoOpt)
            }
            ordered.append(contentsOf: locked)
        }
        return ordered.isEmpty ? options : ordered
    }

    static func bestDirectMuxedMP4URL(from info: PlayerInfo) -> URL? {
        let muxedCandidates = info.formats
            .filter {
                $0.mimeType.hasPrefix("video/mp4")
                    && $0.mimeType.contains(", ")
                    && $0.url != nil
                    && !($0.url?.absoluteString.contains("c=TVHTML5") ?? false)
            }
            .sorted { ($0.height, $0.bitrate ?? 0) > ($1.height, $1.bitrate ?? 0) }

        if let best = muxedCandidates.first?.url {
            return stripALRParameter(best)
        }
        if let fallback = info.bestMuxedDownloadURL,
            !fallback.absoluteString.contains("c=TVHTML5")
        {
            return stripALRParameter(fallback)
        }
        return nil
    }

    static func stripALRParameter(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let items = comps.queryItems,
            items.contains(where: { $0.name == "alr" })
        else { return url }
        comps.queryItems = items.filter { $0.name != "alr" }
        return comps.url ?? url
    }

    // MARK: - Auxiliary Metadata (Related Videos with Search Fallback + SponsorBlock)

    private func loadAuxiliaryMetadata(videoId: String, isOffline: Bool) {
        guard !isOffline else { return }
        comments.load(videoId: videoId)
        let videoTitle = video.title
        let channelTitle = video.channelTitle
        metadataTask?.cancel()
        metadataTask = Task { @MainActor [weak self] in
            guard let self else { return }

            // Ensure subtitles / caption tracks are available even if JS-less clients omitted them
            if self.captions.availableCaptions.isEmpty {
                if let webInfo = try? await self.api.fetchPlayerInfoWebSafari(videoId: videoId),
                    !Task.isCancelled,
                    !webInfo.captionTracks.isEmpty
                {
                    self.ingestCaptionTracks(webInfo.captionTracks)
                }
            }

            // SponsorBlock
            if self.settings.sponsorBlockEnabled, !self.settings.activeSponsorCategories.isEmpty {
                let excluded = self.video.channelId.map {
                    self.settings.sponsorBlockExcludedChannels.keys.contains($0)
                } ?? false
                if !excluded {
                    let cats = self.settings.activeSponsorCategories
                    let minDur = self.settings.sponsorBlockMinSegmentDuration
                    let segs = await self.sponsorService.fetchSegments(videoId: videoId, categories: cats)
                    if !Task.isCancelled {
                        self.sponsorSegments = minDur > 0 ? segs.filter { ($0.end - $0.start) >= minDur } : segs
                    }
                }
            }

            guard !Task.isCancelled else { return }

            // Related videos + chapters (cache-first, then /next, then search fallback if YouTube /next returns 0)
            let cached = await VideoPreloadCache.shared.consume(videoId: videoId)
            if let cachedNext = cached.nextInfo {
                self.relatedVideos = cachedNext.relatedVideos.filter { $0.id != videoId }
                self.chapters = cachedNext.chapters
                self.likeStatus = cachedNext.likeStatus
            } else if let fresh = try? await self.api.fetchNextInfo(videoId: videoId), !Task.isCancelled {
                await VideoPreloadCache.shared.store(nextInfo: fresh, for: videoId)
                self.relatedVideos = fresh.relatedVideos.filter { $0.id != videoId }
                self.chapters = fresh.chapters
                self.likeStatus = fresh.likeStatus
            }

            if self.relatedVideos.isEmpty, !Task.isCancelled {
                let fallbackQuery = !videoTitle.isEmpty ? videoTitle : channelTitle
                if !fallbackQuery.isEmpty,
                    let searchResult = try? await self.api.search(query: fallbackQuery),
                    !Task.isCancelled
                {
                    let filtered = searchResult.videos.filter { $0.id != videoId }
                    if !filtered.isEmpty {
                        self.relatedVideos = Array(filtered.prefix(25))
                    }
                }
            }
        }
    }

    // MARK: - SponsorBlock Evaluation

    private func evaluateSponsorBlock(at time: Double) {
        guard settings.sponsorBlockEnabled, !sponsorSegments.isEmpty else {
            if currentToastSegment != nil { currentToastSegment = nil }
            return
        }
        if let active = sponsorSegments.first(where: { time >= $0.start && time < $0.end - 0.25 }) {
            let action = settings.sponsorAction(for: active.category)
            switch action {
            case .skip:
                guard !skippedSegmentIDs.contains(active.id) else { return }
                skippedSegmentIDs.insert(active.id)
                undoSkipTargetTime = active.start
                recentAutoSkip = active
                seek(to: active.end)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    if self?.recentAutoSkip?.id == active.id {
                        self?.recentAutoSkip = nil
                    }
                }
            case .showToast:
                if currentToastSegment?.id != active.id {
                    currentToastSegment = active
                }
            case .nothing:
                if currentToastSegment != nil { currentToastSegment = nil }
            }
        } else if currentToastSegment != nil {
            currentToastSegment = nil
        }
    }
}
#endif
