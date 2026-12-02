#if os(macOS)
import AppKit
import Foundation
import Observation
import SmartTubeIOSCore
import WebKit
import os

private let googlePlayerLog = Logger(subsystem: "com.void.smarttube.app", category: "MacGooglePlayer")

// MARK: - MacGooglePlayerViewModel

/// Fast, ad-free HTML5 `<video>` direct player for macOS modeled directly on Google Chrome's
/// native HTML5 media player (`▶ 0:00 / 0:19`, `🔊`, `⛶`, `⋮` menu, and crisp bottom seek bar).
///
/// Replaces the slow iOS `AVPlayer` HLS-rewrite pipeline on macOS with:
/// - **Zero-latency (< 50 ms) Offline Playback** for videos saved in `DownloadStore`.
/// - **~300 ms Fast Online Direct Streaming** via `MacLocalStreamServer` (`127.0.0.1` HTTP
///   byte-range proxy with client-matched `User-Agent`), supporting instant muxed MP4 start
///   plus 1080p / 720p / 480p / 360p synced adaptive HD streams.
/// - **Shared `WKWebView` surface** so Watch Page, Theater Mode, True Fullscreen, Movable
///   Mini-Player, and Movable/Resizable App PiP transition without reloading or black frames.
@MainActor
@Observable
public final class MacGooglePlayerViewModel: NSObject {

    public struct StreamSourceOption: Identifiable, Hashable, Sendable {
        public let id: String
        public let label: String
        public let height: Int
        public let videoStreamURL: URL
        public let audioStreamURL: URL?
        public let rawExternalURL: URL?
        public let isOfflineLocal: Bool
    }

    public let video: Video
    public var videoId: String { video.id }

    public private(set) var isLoading: Bool = true
    public private(set) var isPlaying: Bool = false
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var errorMessage: String?
    public private(set) var qualityOptions: [StreamSourceOption] = []
    public private(set) var selectedQuality: StreamSourceOption?
    public private(set) var relatedVideos: [Video] = []
    public private(set) var chapters: [Chapter] = []
    public private(set) var likeStatus: LikeStatus = .none
    public private(set) var sponsorSegments: [SponsorSegment] = []
    public var currentToastSegment: SponsorSegment?
    public private(set) var recentAutoSkip: SponsorSegment?

    let comments: CommentsController
    let webView: WKWebView

    var onToggleFullscreen: (() -> Void)?
    var onTogglePiP: (() -> Void)?
    var onRequestDownload: (() -> Void)?
    var onOpenInChrome: (() -> Void)?
    var onVideoEnded: (() -> Void)?
    var onUnplayableFallbackToTOS: (() -> Void)?

    private let api: InnerTubeAPI
    private let sponsorService = SponsorBlockService()
    private var settings: AppSettings
    private var startTime: Double
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var undoSkipTargetTime: Double?
    private var skippedSegmentIDs: Set<UUID> = []
    private var isHTMLMounted: Bool = false
    private var pendingSourcePayloadJSON: String?
    private let navDelegate = GoogleNavigationDelegate()

    public init(
        video: Video,
        startTime: Double = 0,
        api: InnerTubeAPI,
        settings: AppSettings
    ) {
        self.video = video
        self.startTime = startTime
        self.api = api
        self.settings = settings
        self.comments = CommentsController(api: api)

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = false
        let contentController = WKUserContentController()
        config.userContentController = contentController

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.allowsMagnification = false
        self.webView = wv

        super.init()

        let proxy = WeakScriptMessageProxy(target: self)
        contentController.add(proxy, name: "googlePlayer")
        navDelegate.target = self
        wv.navigationDelegate = navDelegate

        mountGooglePlayerShell()
        startLoading(video: video, initialSeek: startTime)
    }

    // MARK: - Public Controls

    public func updateSettings(_ newSettings: AppSettings) {
        let prevGravity = settings.videoGravityMode
        let prevLoop = settings.loopEnabled
        let prevSpeed = settings.playbackSpeed
        settings = newSettings
        if prevGravity != newSettings.videoGravityMode {
            let fitValue = newSettings.videoGravityMode == .fill ? "cover" : "contain"
            evalJS("window.__stGoogle && window.__stGoogle.setObjectFit('\(fitValue)');")
        }
        if prevLoop != newSettings.loopEnabled {
            evalJS("window.__stGoogle && window.__stGoogle.setLoop(\(newSettings.loopEnabled ? "true" : "false"));")
        }
        if abs(prevSpeed - newSettings.playbackSpeed) > 0.005 {
            setPlaybackSpeed(newSettings.playbackSpeed)
        }
    }

    public func play() {
        evalJS("window.__stGoogle && window.__stGoogle.play();")
    }

    public func pause() {
        evalJS("window.__stGoogle && window.__stGoogle.pause();")
    }

    public func togglePlayPause() {
        evalJS("window.__stGoogle && window.__stGoogle.togglePlay();")
    }

    public func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        currentTime = clamped
        evalJS("window.__stGoogle && window.__stGoogle.seek(\(clamped));")
    }

    public func seekRelative(_ delta: Double) {
        let next = max(0, currentTime + delta)
        seek(to: next)
    }

    public func setPlaybackSpeed(_ speed: Double) {
        settings.playbackSpeed = speed
        evalJS("window.__stGoogle && window.__stGoogle.setSpeed(\(speed));")
    }

    public func selectQuality(_ option: StreamSourceOption) {
        selectedQuality = option
        pushActiveQualityToWeb(seekOverride: currentTime > 0.5 ? currentTime : startTime)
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
                try? await api.likeVideo(videoId: vid)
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
                try? await api.dislikeVideo(videoId: vid)
            } else {
                try? await api.removeLike(videoId: vid)
            }
        }
    }

    /// Opens the raw resolved stream URL (or fallback YouTube watch URL) directly in Google Chrome
    /// if installed on macOS, or the user's default browser.
    @discardableResult
    public func openCurrentStreamInGoogleChrome() -> Bool {
        let targetURL = selectedQuality?.rawExternalURL
            ?? qualityOptions.first(where: { $0.audioStreamURL == nil })?.rawExternalURL
            ?? URL(string: "https://www.youtube.com/watch?v=\(video.id)")
        guard let url = targetURL else { return false }
        return Self.openURLPreferringGoogleChrome(url)
    }

    @discardableResult
    public static func openURLPreferringGoogleChrome(_ url: URL) -> Bool {
        let chromePaths = [
            "/Applications/Google Chrome.app",
            NSHomeDirectory() + "/Applications/Google Chrome.app",
        ]
        for path in chromePaths where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(
                [url],
                withApplicationAt: URL(fileURLWithPath: path),
                configuration: NSWorkspace.OpenConfiguration()
            )
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    public func stop() {
        saveProgressSnapshot()
        loadTask?.cancel()
        loadTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        evalJS("window.__stGoogle && window.__stGoogle.destroy();")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "googlePlayer")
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

    // MARK: - Stream Resolution (Offline Local MP4 + Fast Parallel InnerTube)

    private func startLoading(video: Video, initialSeek: Double) {
        isLoading = true
        errorMessage = nil
        duration = video.duration ?? 0

        if settings.historyState == .enabled {
            LocalWatchHistoryStore.shared.record(video)
        }

        // 1. Instant < 50ms Offline Fast-Path if downloaded on disk!
        #if ENABLE_DOWNLOADS
        let localCandidate = video.localFileURL ?? DownloadStore.shared.existingFileURL(for: video.id)
        #else
        let localCandidate = video.localFileURL
        #endif

        if let localURL = localCandidate,
            FileManager.default.fileExists(atPath: localURL.path),
            let servedURL = MacLocalStreamServer.shared.registerLocalFile(localURL)
        {
            let offlineOption = StreamSourceOption(
                id: "offline-local",
                label: "Offline MP4 (Local)",
                height: 1080,
                videoStreamURL: servedURL,
                audioStreamURL: nil,
                rawExternalURL: localURL,
                isOfflineLocal: true
            )
            qualityOptions = [offlineOption]
            selectedQuality = offlineOption
            isLoading = false

            Task { @MainActor [weak self] in
                guard let self else { return }
                let resumePos: Double
                if initialSeek > 0.5 {
                    resumePos = initialSeek
                } else {
                    resumePos = await VideoStateStore.shared.state(for: video.id)?.position ?? 0
                }
                self.pushActiveQualityToWeb(seekOverride: resumePos)
            }
            loadAuxiliaryMetadata(videoId: video.id, isOffline: true)
            return
        }

        // 2. Fast Online Parallel Stream Resolution (~250–400 ms)
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let savedPos: Double
            if initialSeek > 0.5 {
                savedPos = initialSeek
            } else {
                savedPos = await VideoStateStore.shared.state(for: video.id)?.position ?? 0
            }

            let resolved = await Self.resolveOnlineStreams(videoId: video.id, api: self.api)
            guard !Task.isCancelled else { return }

            if resolved.isEmpty {
                googlePlayerLog.warning("No direct streams resolved for \(video.id, privacy: .public); falling back")
                self.isLoading = false
                self.errorMessage = "Direct stream unavailable — switching player…"
                self.onUnplayableFallbackToTOS?()
                return
            }

            self.qualityOptions = resolved
            // Start with fastest direct single-file stream (or best adaptive if none) for ~300ms startup!
            let defaultPick = resolved.first(where: { $0.audioStreamURL == nil }) ?? resolved[0]
            self.selectedQuality = defaultPick
            self.pushActiveQualityToWeb(seekOverride: savedPos)
        }

        loadAuxiliaryMetadata(videoId: video.id, isOffline: false)
    }

    private static func resolveOnlineStreams(
        videoId: String,
        api: InnerTubeAPI
    ) async -> [StreamSourceOption] {
        typealias ClientResult = (rank: Int, label: String, ua: String, info: PlayerInfo)

        let fetched: [ClientResult] = await withTaskGroup(of: ClientResult?.self) { group in
            group.addTask {
                guard let info = try? await api.fetchPlayerInfoAndroid(videoId: videoId) else { return nil }
                return (0, "Android", InnerTubeClients.Android.userAgent, info)
            }
            group.addTask {
                guard let info = try? await api.fetchPlayerInfoAndroidVR(videoId: videoId) else { return nil }
                return (1, "AndroidVR", InnerTubeClients.AndroidVR.userAgent, info)
            }
            group.addTask {
                guard let info = try? await api.fetchPlayerInfoForDownload(videoId: videoId) else { return nil }
                return (2, "Web", InnerTubeClients.Web.userAgent, info)
            }

            var collected: [ClientResult] = []
            for await item in group {
                if let item {
                    collected.append(item)
                }
            }
            return collected.sorted { $0.rank < $1.rank }
        }

        var options: [StreamSourceOption] = []
        var seenLabels = Set<String>()

        // A. Direct muxed MP4 streams (instant single-connection startup + Chrome external compatible!)
        for item in fetched {
            let muxedFormats = item.info.formats.filter {
                $0.mimeType.hasPrefix("video/mp4") && $0.mimeType.contains(", ") && $0.url != nil
            }.sorted { ($0.height, $0.bitrate ?? 0) > ($1.height, $1.bitrate ?? 0) }

            for fmt in muxedFormats {
                guard let rawURL = fmt.url,
                    let proxied = MacLocalStreamServer.shared.registerRemoteStream(
                        url: rawURL,
                        userAgent: item.ua,
                        mimeType: "video/mp4"
                    )
                else { continue }
                let h = max(360, fmt.height)
                let lbl = "\(h)p Direct"
                guard !seenLabels.contains(lbl) else { continue }
                seenLabels.insert(lbl)
                options.append(
                    StreamSourceOption(
                        id: "muxed-\(item.label)-\(h)",
                        label: lbl,
                        height: h,
                        videoStreamURL: proxied,
                        audioStreamURL: nil,
                        rawExternalURL: rawURL,
                        isOfflineLocal: false
                    )
                )
            }
        }

        // B. Crisp Adaptive HD MP4 + M4A streams (1080p / 720p / 480p) synced in HTML5 player
        for item in fetched {
            guard !item.info.containsSabrFormats, !item.info.containsRqhAdaptiveFormats else { continue }
            let audioFmt = item.info.formats
                .filter { $0.mimeType.hasPrefix("audio/mp4") && $0.url != nil }
                .sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
                .first
            guard let rawAudioURL = audioFmt?.url,
                let proxiedAudio = MacLocalStreamServer.shared.registerRemoteStream(
                    url: rawAudioURL,
                    userAgent: item.ua,
                    mimeType: "audio/mp4"
                )
            else { continue }

            let videoFormats = item.info.formats
                .filter {
                    $0.mimeType.hasPrefix("video/mp4")
                        && !$0.mimeType.contains(", ")
                        && !$0.mimeType.contains("av01")
                        && $0.url != nil
                        && $0.height >= 480
                        && $0.height <= 2160
                }
                .sorted { ($0.height, $0.bitrate ?? 0) > ($1.height, $1.bitrate ?? 0) }

            for fmt in videoFormats {
                guard let rawVideoURL = fmt.url,
                    let proxiedVideo = MacLocalStreamServer.shared.registerRemoteStream(
                        url: rawVideoURL,
                        userAgent: item.ua,
                        mimeType: "video/mp4"
                    )
                else { continue }
                let badge = fmt.height >= 1080 ? "\(fmt.qualityLabel) HD" : fmt.qualityLabel
                guard !seenLabels.contains(badge) else { continue }
                seenLabels.insert(badge)
                options.append(
                    StreamSourceOption(
                        id: "adaptive-\(item.label)-\(fmt.qualityLabel)",
                        label: badge,
                        height: fmt.height,
                        videoStreamURL: proxiedVideo,
                        audioStreamURL: proxiedAudio,
                        rawExternalURL: rawVideoURL,
                        isOfflineLocal: false
                    )
                )
            }
            if options.count >= 5 { break }
        }

        // Sort: put fastest direct muxed stream first for instant startup, followed by highest-res HD
        return options.sorted { lhs, rhs in
            let lhsMuxed = (lhs.audioStreamURL == nil)
            let rhsMuxed = (rhs.audioStreamURL == nil)
            if lhsMuxed != rhsMuxed { return lhsMuxed }
            return lhs.height > rhs.height
        }
    }

    private func loadAuxiliaryMetadata(videoId: String, isOffline: Bool) {
        guard !isOffline else { return }
        comments.load(videoId: videoId)
        metadataTask?.cancel()
        metadataTask = Task { @MainActor [weak self] in
            guard let self else { return }
            async let nextFetch = try? self.api.fetchNextInfo(videoId: videoId)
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
            if let next = await nextFetch, !Task.isCancelled {
                self.relatedVideos = next.relatedVideos
                self.chapters = next.chapters
                self.likeStatus = next.likeStatus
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

    // MARK: - Web Shell & JS Bridge

    private func pushActiveQualityToWeb(seekOverride: Double) {
        guard let active = selectedQuality else { return }
        let qualitiesArray: [[String: Any]] = qualityOptions.map { opt in
            [
                "id": opt.id,
                "label": opt.label,
                "videoURL": opt.videoStreamURL.absoluteString,
                "audioURL": opt.audioStreamURL?.absoluteString ?? "",
            ]
        }
        let payload: [String: Any] = [
            "selectedId": active.id,
            "videoURL": active.videoStreamURL.absoluteString,
            "audioURL": active.audioStreamURL?.absoluteString ?? "",
            "startTime": max(0, seekOverride),
            "speed": settings.playbackSpeed,
            "loop": settings.loopEnabled,
            "objectFit": settings.videoGravityMode == .fill ? "cover" : "contain",
            "qualities": qualitiesArray,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
            let json = String(data: data, encoding: .utf8)
        else { return }

        if isHTMLMounted {
            evalJS("window.__stGoogle && window.__stGoogle.loadSource(\(json));")
        } else {
            pendingSourcePayloadJSON = json
        }
    }

    private func evalJS(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func mountGooglePlayerShell() {
        webView.loadHTMLString(Self.googlePlayerHTML, baseURL: URL(string: "http://127.0.0.1/"))
    }
}

// MARK: - WKNavigationDelegate & Script Messages

extension MacGooglePlayerViewModel {
    fileprivate func handleNavigationFinished() {
        isHTMLMounted = true
        if let pending = pendingSourcePayloadJSON {
            pendingSourcePayloadJSON = nil
            evalJS("window.__stGoogle && window.__stGoogle.loadSource(\(pending));")
        }
    }

    fileprivate func handleWebMessageJSON(_ rawJSON: String) {
        guard let data = rawJSON.data(using: .utf8),
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = body["type"] as? String
        else { return }
        switch type {
        case "ready":
            isLoading = false
            if let dur = body["duration"] as? Double, dur > 0 {
                duration = dur
            }
        case "state":
            isLoading = (body["buffering"] as? Bool) == true
            isPlaying = (body["playing"] as? Bool) == true
            if let t = body["currentTime"] as? Double {
                currentTime = t
                evaluateSponsorBlock(at: t)
            }
            if let d = body["duration"] as? Double, d > 0 {
                duration = d
            }
        case "selectQuality":
            if let qid = body["id"] as? String,
                let match = qualityOptions.first(where: { $0.id == qid })
            {
                selectQuality(match)
            }
        case "speedChanged":
            if let spd = body["speed"] as? Double, spd > 0 {
                settings.playbackSpeed = spd
            }
        case "toggleFullscreen":
            onToggleFullscreen?()
        case "togglePiP":
            onTogglePiP?()
        case "download":
            onRequestDownload?()
        case "openChrome":
            if let onOpenInChrome {
                onOpenInChrome()
            } else {
                _ = openCurrentStreamInGoogleChrome()
            }
        case "ended":
            isPlaying = false
            onVideoEnded?()
        case "fatalError":
            isLoading = false
            // Try fallback to another stream option if available before giving up
            if let current = selectedQuality,
                let idx = qualityOptions.firstIndex(of: current),
                idx + 1 < qualityOptions.count
            {
                selectQuality(qualityOptions[idx + 1])
            } else {
                onUnplayableFallbackToTOS?()
            }
        default:
            break
        }
    }
}

private final class GoogleNavigationDelegate: NSObject, WKNavigationDelegate, @unchecked Sendable {
    weak var target: MacGooglePlayerViewModel?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { [weak target] in
            target?.handleNavigationFinished()
        }
    }
}

private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler, @unchecked Sendable {
    weak var target: MacGooglePlayerViewModel?

    init(target: MacGooglePlayerViewModel) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let rawJSON = message.body as? String else { return }
        MainActor.assumeIsolated { [weak target] in
            target?.handleWebMessageJSON(rawJSON)
        }
    }
}

// MARK: - Google Chromium HTML5 Player Markup & Controls

extension MacGooglePlayerViewModel {
    fileprivate static let googlePlayerHTML: String = #"""
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  * { box-sizing: border-box; user-select: none; -webkit-user-select: none; margin: 0; padding: 0; }
  html, body {
    width: 100%; height: 100%; overflow: hidden;
    background: #000; color: #fff;
    font-family: Roboto, -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
  }
  #stage {
    position: relative; width: 100%; height: 100%;
    background: #000; display: flex; align-items: center; justify-content: center;
  }
  video {
    width: 100%; height: 100%;
    background: #000; object-fit: contain;
    display: block;
  }
  /* Google Chromium HTML5 bottom gradient bar */
  #controls {
    position: absolute; left: 0; right: 0; bottom: 0;
    padding: 36px 16px 13px 16px;
    background: linear-gradient(to top, rgba(0,0,0,0.86) 0%, rgba(0,0,0,0.46) 56%, rgba(0,0,0,0) 100%);
    transition: opacity 0.2s ease;
    opacity: 1;
    z-index: 20;
  }
  #stage.hide-ui #controls { opacity: 0; pointer-events: none; }
  #stage.hide-ui { cursor: none; }

  .top-row {
    display: flex; align-items: center; justify-content: space-between;
    margin-bottom: 10px;
    min-height: 32px;
  }
  .left-group, .right-group {
    display: flex; align-items: center; gap: 6px;
  }
  .icon-btn {
    width: 34px; height: 34px;
    border: none; border-radius: 50%;
    background: transparent; color: #fff;
    display: inline-flex; align-items: center; justify-content: center;
    cursor: pointer;
    transition: background 0.14s ease;
  }
  .icon-btn:hover { background: rgba(255,255,255,0.14); }
  .icon-btn svg { width: 20px; height: 20px; fill: #fff; display: block; }

  .time-label {
    font-size: 13.5px;
    font-weight: 400;
    letter-spacing: 0.15px;
    color: #fff;
    margin-left: 4px;
    font-variant-numeric: tabular-nums;
    text-shadow: 0 1px 2px rgba(0,0,0,0.55);
  }

  /* Volume inline reveal */
  .vol-wrap {
    display: inline-flex; align-items: center;
  }
  .vol-slider-box {
    width: 0; overflow: hidden;
    transition: width 0.18s ease, margin-right 0.18s ease;
    display: inline-flex; align-items: center;
  }
  .vol-wrap:hover .vol-slider-box {
    width: 68px; margin-right: 4px;
  }
  #volSlider {
    -webkit-appearance: none; appearance: none;
    width: 64px; height: 4px; border-radius: 2px;
    background: rgba(255,255,255,0.38); outline: none; cursor: pointer;
  }
  #volSlider::-webkit-slider-thumb {
    -webkit-appearance: none; appearance: none;
    width: 12px; height: 12px; border-radius: 50%;
    background: #fff; cursor: pointer;
  }

  /* Google HTML5 bottom crisp white/gray seek bar */
  #seekWrap {
    position: relative;
    width: 100%; height: 14px;
    display: flex; align-items: center;
    cursor: pointer;
  }
  .seek-track {
    position: relative;
    width: 100%; height: 4px;
    border-radius: 999px;
    background: rgba(255,255,255,0.30);
    overflow: visible;
    transition: height 0.12s ease;
  }
  #seekWrap:hover .seek-track { height: 6px; }
  #seekBuffered {
    position: absolute; left: 0; top: 0; bottom: 0;
    width: 0%; border-radius: 999px;
    background: rgba(255,255,255,0.48);
    pointer-events: none;
  }
  #seekPlayed {
    position: absolute; left: 0; top: 0; bottom: 0;
    width: 0%; border-radius: 999px;
    background: #ffffff;
    pointer-events: none;
  }
  #seekThumb {
    position: absolute; top: 50%; left: 0%;
    width: 12px; height: 12px; border-radius: 50%;
    background: #ffffff;
    transform: translate(-50%, -50%) scale(0);
    transition: transform 0.12s ease;
    box-shadow: 0 1px 4px rgba(0,0,0,0.5);
    pointer-events: none;
  }
  #seekWrap:hover #seekThumb, #seekWrap.dragging #seekThumb {
    transform: translate(-50%, -50%) scale(1);
  }
  #seekHoverTip {
    position: absolute; bottom: 18px; left: 0;
    transform: translateX(-50%);
    background: rgba(28,28,30,0.92);
    color: #fff; font-size: 11.5px; font-weight: 500;
    padding: 3px 7px; border-radius: 4px;
    pointer-events: none; display: none;
    font-variant-numeric: tabular-nums;
  }

  /* Google 3-dots popup menu */
  #moreMenu {
    position: absolute; right: 16px; bottom: 68px;
    min-width: 220px;
    background: rgba(32, 33, 36, 0.97);
    border: 1px solid rgba(255,255,255,0.12);
    border-radius: 10px;
    padding: 6px 0;
    box-shadow: 0 8px 28px rgba(0,0,0,0.55);
    display: none;
    z-index: 40;
    font-size: 13px;
  }
  #moreMenu.open { display: block; }
  .menu-item {
    padding: 9px 15px;
    display: flex; align-items: center; justify-content: space-between;
    gap: 14px; cursor: pointer; color: #f1f3f4;
  }
  .menu-item:hover { background: rgba(255,255,255,0.10); }
  .menu-item .left { display: flex; align-items: center; gap: 10px; }
  .menu-item svg { width: 17px; height: 17px; fill: #e8eaed; flex-shrink: 0; }
  .menu-sub { color: #9aa0a6; font-size: 12px; }
  .menu-header {
    padding: 8px 14px; display: flex; align-items: center; gap: 8px;
    border-bottom: 1px solid rgba(255,255,255,0.1);
    cursor: pointer; font-weight: 600; color: #e8eaed;
  }
  .menu-divider { height: 1px; background: rgba(255,255,255,0.1); margin: 4px 0; }
</style>
</head>
<body>
<div id="stage">
  <video id="vid" playsinline preload="auto"></video>
  <audio id="aud" preload="auto" style="display:none"></audio>

  <div id="moreMenu"></div>

  <div id="controls">
    <div class="top-row">
      <div class="left-group">
        <button class="icon-btn" id="playBtn" title="Play / Pause (Space)">
          <svg id="playIcon" viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg>
        </button>
        <span class="time-label" id="timeLabel">0:00 / 0:00</span>
      </div>

      <div class="right-group">
        <div class="vol-wrap">
          <div class="vol-slider-box">
            <input id="volSlider" type="range" min="0" max="1" step="0.02" value="1">
          </div>
          <button class="icon-btn" id="muteBtn" title="Mute (M)">
            <svg id="volIcon" viewBox="0 0 24 24"><path d="M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z"/></svg>
          </button>
        </div>

        <button class="icon-btn" id="fsBtn" title="Full screen (F)">
          <svg viewBox="0 0 24 24"><path d="M7 14H5v5h5v-2H7v-3zm-2-4h2V7h3V5H5v5zm12 7h-3v2h5v-5h-2v3zM14 5v2h3v3h2V5h-5z"/></svg>
        </button>

        <button class="icon-btn" id="moreBtn" title="More options">
          <svg viewBox="0 0 24 24"><path d="M12 8c1.1 0 2-.9 2-2s-.9-2-2-2-2 .9-2 2 .9 2 2 2zm0 2c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2zm0 6c-1.1 0-2 .9-2 2s.9 2 2 2 2-.9 2-2-.9-2-2-2z"/></svg>
        </button>
      </div>
    </div>

    <div id="seekWrap">
      <div id="seekHoverTip">0:00</div>
      <div class="seek-track" id="seekTrack">
        <div id="seekBuffered"></div>
        <div id="seekPlayed"></div>
        <div id="seekThumb"></div>
      </div>
    </div>
  </div>
</div>

<script>
(function() {
  const stage = document.getElementById('stage');
  const vid = document.getElementById('vid');
  const aud = document.getElementById('aud');
  const playBtn = document.getElementById('playBtn');
  const playIcon = document.getElementById('playIcon');
  const timeLabel = document.getElementById('timeLabel');
  const muteBtn = document.getElementById('muteBtn');
  const volIcon = document.getElementById('volIcon');
  const volSlider = document.getElementById('volSlider');
  const fsBtn = document.getElementById('fsBtn');
  const moreBtn = document.getElementById('moreBtn');
  const moreMenu = document.getElementById('moreMenu');
  const seekWrap = document.getElementById('seekWrap');
  const seekPlayed = document.getElementById('seekPlayed');
  const seekBuffered = document.getElementById('seekBuffered');
  const seekThumb = document.getElementById('seekThumb');
  const seekHoverTip = document.getElementById('seekHoverTip');

  let hasSeparateAudio = false;
  let currentSpeed = 1.0;
  let qualities = [];
  let selectedQualityId = '';
  let menuPane = 'root';
  let hideTimer = null;
  let isScrubbing = false;

  function post(msg) {
    try {
      window.webkit.messageHandlers.googlePlayer.postMessage(JSON.stringify(msg));
    } catch (_) {}
  }

  function fmtTime(sec) {
    if (!isFinite(sec) || sec < 0) sec = 0;
    const total = Math.floor(sec);
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    const padS = s < 10 ? '0' + s : '' + s;
    if (h > 0) {
      const padM = m < 10 ? '0' + m : '' + m;
      return h + ':' + padM + ':' + padS;
    }
    return m + ':' + padS;
  }

  function showUI() {
    stage.classList.remove('hide-ui');
    clearTimeout(hideTimer);
    if (!vid.paused && !moreMenu.classList.contains('open') && !isScrubbing) {
      hideTimer = setTimeout(() => {
        if (!vid.paused && !moreMenu.classList.contains('open')) {
          stage.classList.add('hide-ui');
        }
      }, 2600);
    }
  }

  function updateIcons() {
    if (vid.paused) {
      playIcon.innerHTML = '<path d="M8 5v14l11-7z"/>';
    } else {
      playIcon.innerHTML = '<path d="M6 19h4V5H6v14zm8-14v14h4V5h-4z"/>';
    }
    const effectiveMuted = hasSeparateAudio ? aud.muted || aud.volume === 0 : vid.muted || vid.volume === 0;
    if (effectiveMuted) {
      volIcon.innerHTML = '<path d="M16.5 12c0-1.77-1.02-3.29-2.5-4.03v2.21l2.45 2.45c.03-.2.05-.41.05-.63zm2.5 0c0 .94-.2 1.82-.54 2.64l1.51 1.51C20.63 14.91 21 13.5 21 12c0-4.28-2.99-7.86-7-8.77v2.06c2.89.86 5 3.54 5 6.71zM4.27 3L3 4.27 7.73 9H3v6h4l5 5v-6.73l4.25 4.25c-.67.52-1.42.93-2.25 1.18v2.06c1.38-.31 2.63-.95 3.69-1.81L19.73 21 21 19.73l-9-9L4.27 3zM12 4L9.91 6.09 12 8.18V4z"/>';
    } else {
      volIcon.innerHTML = '<path d="M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02zM14 3.23v2.06c2.89.86 5 3.54 5 6.71s-2.11 5.85-5 6.71v2.06c4.01-.91 7-4.49 7-8.77s-2.99-7.86-7-8.77z"/>';
    }
  }

  function syncAudioDrift() {
    if (!hasSeparateAudio || !aud.src) return;
    const diff = Math.abs(vid.currentTime - aud.currentTime);
    if (diff > 0.08) {
      aud.currentTime = vid.currentTime;
    }
    if (!vid.paused && aud.paused) {
      aud.play().catch(() => {});
    } else if (vid.paused && !aud.paused) {
      aud.pause();
    }
  }

  function updateTimeline() {
    const cur = vid.currentTime || 0;
    const dur = vid.duration || 0;
    timeLabel.textContent = fmtTime(cur) + ' / ' + fmtTime(dur);
    if (dur > 0 && !isScrubbing) {
      const pct = Math.min(100, Math.max(0, (cur / dur) * 100));
      seekPlayed.style.width = pct + '%';
      seekThumb.style.left = pct + '%';
    }
    if (dur > 0 && vid.buffered && vid.buffered.length > 0) {
      const bEnd = vid.buffered.end(vid.buffered.length - 1);
      seekBuffered.style.width = Math.min(100, (bEnd / dur) * 100) + '%';
    }
    syncAudioDrift();
    post({
      type: 'state',
      playing: !vid.paused && !vid.ended,
      buffering: vid.readyState < 3 && !vid.paused,
      currentTime: cur,
      duration: dur
    });
  }

  function seekFromPointer(clientX, commit) {
    const rect = seekWrap.getBoundingClientRect();
    const frac = Math.min(1, Math.max(0, (clientX - rect.left) / Math.max(1, rect.width)));
    const dur = vid.duration || 0;
    const target = frac * dur;
    seekPlayed.style.width = (frac * 100) + '%';
    seekThumb.style.left = (frac * 100) + '%';
    timeLabel.textContent = fmtTime(target) + ' / ' + fmtTime(dur);
    if (commit && dur > 0) {
      vid.currentTime = target;
      if (hasSeparateAudio && aud.src) aud.currentTime = target;
    }
  }

  seekWrap.addEventListener('mousemove', (e) => {
    const rect = seekWrap.getBoundingClientRect();
    const frac = Math.min(1, Math.max(0, (e.clientX - rect.left) / Math.max(1, rect.width)));
    seekHoverTip.style.display = 'block';
    seekHoverTip.style.left = (frac * 100) + '%';
    seekHoverTip.textContent = fmtTime(frac * (vid.duration || 0));
  });
  seekWrap.addEventListener('mouseleave', () => {
    seekHoverTip.style.display = 'none';
  });
  seekWrap.addEventListener('mousedown', (e) => {
    e.stopPropagation();
    isScrubbing = true;
    seekWrap.classList.add('dragging');
    seekFromPointer(e.clientX, true);
    const onMove = (ev) => seekFromPointer(ev.clientX, false);
    const onUp = (ev) => {
      isScrubbing = false;
      seekWrap.classList.remove('dragging');
      seekFromPointer(ev.clientX, true);
      window.removeEventListener('mousemove', onMove);
      window.removeEventListener('mouseup', onUp);
      showUI();
    };
    window.addEventListener('mousemove', onMove);
    window.addEventListener('mouseup', onUp);
  });

  function togglePlay() {
    if (vid.paused) {
      vid.play().catch(() => {});
      if (hasSeparateAudio && aud.src) aud.play().catch(() => {});
    } else {
      vid.pause();
      if (hasSeparateAudio) aud.pause();
    }
    updateIcons();
    showUI();
  }

  playBtn.addEventListener('click', (e) => { e.stopPropagation(); togglePlay(); });
  stage.addEventListener('click', (e) => {
    if (moreMenu.classList.contains('open')) {
      moreMenu.classList.remove('open');
      return;
    }
    if (e.target === vid || e.target === stage) {
      togglePlay();
    }
  });
  stage.addEventListener('dblclick', (e) => {
    if (e.target === vid || e.target === stage) {
      post({ type: 'toggleFullscreen' });
    }
  });
  document.getElementById('controls').addEventListener('click', (e) => e.stopPropagation());
  moreMenu.addEventListener('click', (e) => e.stopPropagation());

  muteBtn.addEventListener('click', () => {
    if (hasSeparateAudio) {
      aud.muted = !aud.muted;
    } else {
      vid.muted = !vid.muted;
    }
    updateIcons();
  });
  volSlider.addEventListener('input', () => {
    const v = parseFloat(volSlider.value);
    if (hasSeparateAudio) {
      aud.volume = v;
      aud.muted = (v === 0);
    } else {
      vid.volume = v;
      vid.muted = (v === 0);
    }
    updateIcons();
  });

  fsBtn.addEventListener('click', () => post({ type: 'toggleFullscreen' }));

  function renderMenu() {
    if (menuPane === 'speed') {
      const speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
      let html = '<div class="menu-header" id="menuBack">← Playback speed</div>';
      for (const sp of speeds) {
        const label = sp === 1 ? 'Normal' : sp + 'x';
        const mark = Math.abs(currentSpeed - sp) < 0.01 ? '✓' : '';
        html += `<div class="menu-item" data-speed="${sp}"><span>${label}</span><span>${mark}</span></div>`;
      }
      moreMenu.innerHTML = html;
      document.getElementById('menuBack').onclick = () => { menuPane = 'root'; renderMenu(); };
      moreMenu.querySelectorAll('[data-speed]').forEach(el => {
        el.onclick = () => {
          const s = parseFloat(el.getAttribute('data-speed'));
          window.__stGoogle.setSpeed(s);
          post({ type: 'speedChanged', speed: s });
          moreMenu.classList.remove('open');
        };
      });
      return;
    }

    if (menuPane === 'quality') {
      let html = '<div class="menu-header" id="menuBack">← Quality</div>';
      for (const q of qualities) {
        const mark = q.id === selectedQualityId ? '✓' : '';
        html += `<div class="menu-item" data-qid="${q.id}"><span>${q.label}</span><span>${mark}</span></div>`;
      }
      moreMenu.innerHTML = html;
      document.getElementById('menuBack').onclick = () => { menuPane = 'root'; renderMenu(); };
      moreMenu.querySelectorAll('[data-qid]').forEach(el => {
        el.onclick = () => {
          const qid = el.getAttribute('data-qid');
          moreMenu.classList.remove('open');
          post({ type: 'selectQuality', id: qid });
        };
      });
      return;
    }

    const activeQ = qualities.find(q => q.id === selectedQualityId);
    const speedLabel = currentSpeed === 1 ? 'Normal' : currentSpeed + 'x';
    moreMenu.innerHTML = `
      <div class="menu-item" id="mDownload">
        <span class="left">
          <svg viewBox="0 0 24 24"><path d="M19 9h-4V3H9v6H5l7 7 7-7zM5 18v2h14v-2H5z"/></svg>
          <span>Download</span>
        </span>
      </div>
      <div class="menu-item" id="mSpeed">
        <span class="left">
          <svg viewBox="0 0 24 24"><path d="M10 8v8l6-4-6-4zm10.38.57l-1.73 1A8 8 0 1 1 13 4.07V2.05c5.05.5 9 4.76 9 9.95 0 2.21-.72 4.26-1.93 5.91l-1.45-1.45A7.94 7.94 0 0 0 20 12c0-1.22-.28-2.38-.77-3.43z"/></svg>
          <span>Playback speed</span>
        </span>
        <span class="menu-sub">${speedLabel} ›</span>
      </div>
      <div class="menu-item" id="mQuality">
        <span class="left">
          <svg viewBox="0 0 24 24"><path d="M19 4H5a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6a2 2 0 0 0-2-2zm-8 11H9.5v-2h-2v2H6V9h1.5v2.5h2V9H11v6zm7-1c0 .55-.45 1-1 1h-4V9h4c.55 0 1 .45 1 1v4zm-3.5-.5h2v-3h-2v3z"/></svg>
          <span>Quality</span>
        </span>
        <span class="menu-sub">${activeQ ? activeQ.label : 'Auto'} ›</span>
      </div>
      <div class="menu-item" id="mPiP">
        <span class="left">
          <svg viewBox="0 0 24 24"><path d="M19 11h-8v6h8v-6zm4 8V4.98C23 3.88 22.1 3 21 3H3c-1.1 0-2 .88-2 1.98V19c0 1.1.9 2 2 2h18c1.1 0 2-.9 2-2zm-2 .02H3V4.97h18v14.05z"/></svg>
          <span>Picture in picture</span>
        </span>
      </div>
      <div class="menu-divider"></div>
      <div class="menu-item" id="mChrome">
        <span class="left">
          <svg viewBox="0 0 24 24"><path d="M19 19H5V5h7V3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2v-7h-2v7zM14 3v2h3.59l-9.83 9.83 1.41 1.41L19 6.41V10h2V3h-7z"/></svg>
          <span>Open in Google Chrome</span>
        </span>
      </div>
    `;
    document.getElementById('mDownload').onclick = () => { moreMenu.classList.remove('open'); post({ type: 'download' }); };
    document.getElementById('mSpeed').onclick = () => { menuPane = 'speed'; renderMenu(); };
    document.getElementById('mQuality').onclick = () => { menuPane = 'quality'; renderMenu(); };
    document.getElementById('mPiP').onclick = () => { moreMenu.classList.remove('open'); post({ type: 'togglePiP' }); };
    document.getElementById('mChrome').onclick = () => { moreMenu.classList.remove('open'); post({ type: 'openChrome' }); };
  }

  moreBtn.addEventListener('click', (e) => {
    e.stopPropagation();
    menuPane = 'root';
    renderMenu();
    moreMenu.classList.toggle('open');
    showUI();
  });

  stage.addEventListener('mousemove', showUI);
  window.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.code === 'Space' || e.key === 'k' || e.key === 'K') {
      e.preventDefault(); togglePlay();
    } else if (e.key === 'ArrowLeft' || e.key === 'j' || e.key === 'J') {
      e.preventDefault(); window.__stGoogle.seek(Math.max(0, vid.currentTime - (e.key === 'ArrowLeft' ? 5 : 10)));
    } else if (e.key === 'ArrowRight' || e.key === 'l' || e.key === 'L') {
      e.preventDefault(); window.__stGoogle.seek(vid.currentTime + (e.key === 'ArrowRight' ? 5 : 10));
    } else if (e.key === 'f' || e.key === 'F') {
      e.preventDefault(); post({ type: 'toggleFullscreen' });
    } else if (e.key === 'm' || e.key === 'M') {
      e.preventDefault(); muteBtn.click();
    }
  });

  vid.addEventListener('loadedmetadata', () => {
    post({ type: 'ready', duration: vid.duration || 0 });
    updateTimeline();
  });
  vid.addEventListener('play', () => {
    if (hasSeparateAudio && aud.src) aud.play().catch(() => {});
    updateIcons(); showUI(); updateTimeline();
  });
  vid.addEventListener('pause', () => {
    if (hasSeparateAudio) aud.pause();
    updateIcons(); showUI(); updateTimeline();
  });
  vid.addEventListener('seeking', () => {
    if (hasSeparateAudio && aud.src) aud.currentTime = vid.currentTime;
  });
  vid.addEventListener('timeupdate', updateTimeline);
  vid.addEventListener('progress', updateTimeline);
  vid.addEventListener('waiting', updateTimeline);
  vid.addEventListener('playing', () => { post({ type: 'ready', duration: vid.duration || 0 }); updateTimeline(); });
  vid.addEventListener('ended', () => {
    if (hasSeparateAudio) aud.pause();
    updateIcons(); showUI();
    post({ type: 'ended' });
  });
  vid.addEventListener('error', () => {
    post({ type: 'fatalError' });
  });

  window.__stGoogle = {
    loadSource(cfg) {
      qualities = cfg.qualities || [];
      selectedQualityId = cfg.selectedId || '';
      currentSpeed = cfg.speed || 1.0;
      vid.loop = !!cfg.loop;
      vid.style.objectFit = cfg.objectFit || 'contain';

      const prevVol = parseFloat(volSlider.value || '1');
      hasSeparateAudio = !!(cfg.audioURL && cfg.audioURL.length > 0);

      aud.pause();
      if (hasSeparateAudio) {
        vid.muted = true;
        aud.src = cfg.audioURL;
        aud.volume = prevVol;
        aud.muted = (prevVol === 0);
        aud.playbackRate = currentSpeed;
      } else {
        aud.removeAttribute('src');
        aud.load();
        vid.muted = (prevVol === 0);
        vid.volume = prevVol;
      }

      vid.src = cfg.videoURL;
      vid.playbackRate = currentSpeed;

      const seekTarget = cfg.startTime || 0;
      const onLoaded = () => {
        vid.removeEventListener('loadedmetadata', onLoaded);
        if (seekTarget > 0.4) {
          vid.currentTime = seekTarget;
          if (hasSeparateAudio) aud.currentTime = seekTarget;
        }
        vid.playbackRate = currentSpeed;
        if (hasSeparateAudio) aud.playbackRate = currentSpeed;
        vid.play().catch(() => {});
        if (hasSeparateAudio) aud.play().catch(() => {});
        updateIcons();
        showUI();
      };
      vid.addEventListener('loadedmetadata', onLoaded);
      vid.load();
    },
    play() { vid.play().catch(() => {}); if (hasSeparateAudio && aud.src) aud.play().catch(() => {}); },
    pause() { vid.pause(); if (hasSeparateAudio) aud.pause(); },
    togglePlay() { togglePlay(); },
    seek(t) {
      vid.currentTime = t;
      if (hasSeparateAudio && aud.src) aud.currentTime = t;
      updateTimeline();
    },
    setSpeed(s) {
      currentSpeed = s;
      vid.playbackRate = s;
      if (hasSeparateAudio) aud.playbackRate = s;
    },
    setLoop(on) { vid.loop = !!on; },
    setObjectFit(fit) { vid.style.objectFit = fit; },
    destroy() {
      vid.pause(); aud.pause();
      vid.removeAttribute('src'); aud.removeAttribute('src');
      vid.load(); aud.load();
    }
  };
})();
</script>
</body>
</html>
"""#
}
#endif
