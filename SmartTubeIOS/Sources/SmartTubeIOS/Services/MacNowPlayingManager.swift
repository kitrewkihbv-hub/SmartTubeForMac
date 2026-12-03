#if os(macOS)
import AppKit
import Foundation
import MediaPlayer
import SmartTubeIOSCore

// MARK: - MacNowPlayingManager

/// Publishes active SmartTube playback to the macOS Menu Bar / Control Center
/// "Now Playing" widget and binds hardware media keys (Play/Pause, Next/Previous,
/// Scrubbing, and AirPods gestures) via `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`.
@MainActor
public final class MacNowPlayingManager {
    public static let shared = MacNowPlayingManager()

    private weak var coordinator: MacPlayerCoordinator?
    private var commandsInstalled = false
    private var currentArtworkVideoId: String?
    private var cachedArtwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var lastPublishedSecond: Int = -1
    private var lastPublishedPlaying: Bool?
    private var lastPublishedVideoId: String?

    private init() {}

    public func bind(to coordinator: MacPlayerCoordinator) {
        self.coordinator = coordinator
        installRemoteCommandsIfNeeded()
    }

    private func installRemoteCommandsIfNeeded() {
        guard !commandsInstalled else { return }
        commandsInstalled = true

        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let coord = self?.coordinator else { return }
                if !coord.isActivelyPlaying {
                    coord.togglePlayPause()
                }
                self?.publishNowPlaying(force: true)
            }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let coord = self?.coordinator else { return }
                if coord.isActivelyPlaying {
                    coord.togglePlayPause()
                }
                self?.publishNowPlaying(force: true)
            }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.coordinator?.togglePlayPause()
                self?.publishNowPlaying(force: true)
            }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.coordinator?.playNext()
            }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let coord = self?.coordinator {
                    if coord.currentPlaybackTime > 4 || !coord.canGoBack {
                        coord.seek(to: 0)
                    } else {
                        coord.playPrevious()
                    }
                    self?.publishNowPlaying(force: true)
                }
            }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = posEvent.positionTime
            Task { @MainActor [weak self] in
                self?.coordinator?.seek(to: targetTime)
                self?.publishNowPlaying(force: true)
            }
            return .success
        }

        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }

    public func notifyVideoStarted(_ video: Video) {
        installRemoteCommandsIfNeeded()
        if currentArtworkVideoId != video.id {
            currentArtworkVideoId = video.id
            cachedArtwork = nil
            loadArtwork(for: video)
        }
        publishNowPlaying(force: true)
    }

    public func publishNowPlaying(force: Bool = false) {
        guard let coordinator, let video = coordinator.currentVideo else {
            clear()
            return
        }
        installRemoteCommandsIfNeeded()

        let playing = coordinator.isActivelyPlaying
        let elapsed = max(0, coordinator.currentPlaybackTime)
        let dur = max(0, coordinator.currentDuration)
        let wholeSec = Int(elapsed.rounded(.down))

        if !force,
            lastPublishedVideoId == video.id,
            lastPublishedPlaying == playing,
            abs(wholeSec - lastPublishedSecond) < 2
        {
            return
        }

        lastPublishedVideoId = video.id
        lastPublishedPlaying = playing
        lastPublishedSecond = wholeSec

        if currentArtworkVideoId != video.id {
            currentArtworkVideoId = video.id
            cachedArtwork = nil
            loadArtwork(for: video)
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: coordinator.displayTitle,
            MPMediaItemPropertyArtist: coordinator.displayChannelTitle.isEmpty ? "YouTube" : coordinator.displayChannelTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? coordinator.currentPlaybackSpeed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if dur > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = dur
        }
        if let cachedArtwork {
            info[MPMediaItemPropertyArtwork] = cachedArtwork
        }

        let infoCenter = MPNowPlayingInfoCenter.default()
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = playing ? .playing : .paused
    }

    public func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        currentArtworkVideoId = nil
        cachedArtwork = nil
        lastPublishedVideoId = nil
        lastPublishedPlaying = nil
        lastPublishedSecond = -1
        let infoCenter = MPNowPlayingInfoCenter.default()
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
    }

    private func loadArtwork(for video: Video) {
        artworkTask?.cancel()
        guard let thumbURL = video.highQualityThumbnailURL ?? video.thumbnailURL else { return }
        let targetId = video.id
        artworkTask = Task { @MainActor [weak self] in
            var req = URLRequest(url: thumbURL, timeoutInterval: 8)
            req.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                !Task.isCancelled,
                let nsImage = NSImage(data: data),
                nsImage.size.width > 0
            else { return }
            guard let self, self.currentArtworkVideoId == targetId else { return }
            let size = nsImage.size
            self.cachedArtwork = MPMediaItemArtwork(boundsSize: size) { _ in
                nsImage
            }
            self.publishNowPlaying(force: true)
        }
    }
}
#endif
