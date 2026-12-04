#if os(macOS)
import AppKit
import AVFoundation
import MediaPlayer
import SmartTubeIOSCore

// File-scope factory — deliberately nonisolated so MPMediaItemArtwork can invoke the
// returned closure from MediaPlayer's internal serial queue without triggering Swift 6
// actor-isolation assertions. Captures `Data` (Sendable) instead of `NSImage`.
private func makeNonisolatedArtworkProvider(data: Data, size: CGSize) -> @Sendable (CGSize) -> NSImage {
    { _ in NSImage(data: data) ?? NSImage(size: size) }
}

extension MacGooglePlayerViewModel {

    func publishNowPlaying() {
        guard !isStopped else { return }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelTitle,
            MPMediaItemPropertyMediaType: MPMediaType.anyVideo.rawValue,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(playbackRate),
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let artwork = nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        } else {
            loadNowPlayingArtworkIfNeeded()
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    func clearNowPlaying() {
        nowPlayingArtworkTask?.cancel()
        nowPlayingArtworkTask = nil
        nowPlayingArtwork = nil
        nowPlayingArtworkVideoId = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func loadNowPlayingArtworkIfNeeded() {
        let vid = video.id
        guard nowPlayingArtworkVideoId != vid,
              nowPlayingArtworkTask == nil,
              let url = video.thumbnailURL
        else { return }

        nowPlayingArtworkVideoId = vid
        nowPlayingArtworkTask = Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let image = NSImage(data: data)
            else {
                await MainActor.run { [weak self] in
                    self?.nowPlayingArtworkTask = nil
                }
                return
            }
            let size = image.size
            let artwork = MPMediaItemArtwork(
                boundsSize: size,
                requestHandler: makeNonisolatedArtworkProvider(data: data, size: size)
            )
            await MainActor.run { [weak self] in
                guard let self, !self.isStopped, self.video.id == vid else { return }
                self.nowPlayingArtwork = artwork
                self.nowPlayingArtworkTask = nil
                self.publishNowPlaying()
            }
        }
    }
}
#endif
