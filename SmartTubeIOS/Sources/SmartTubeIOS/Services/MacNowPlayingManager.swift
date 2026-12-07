#if os(macOS)
import AppKit
import Foundation
import IOKit.pwr_mgt
import MediaPlayer
import SmartTubeIOSCore

// MARK: - MacNowPlayingManager

/// Publishes active SmartTube playback to the macOS Menu Bar / Control Center
/// "Now Playing" widget and holds a display-sleep activity assertion when
/// `preventDisplaySleepDuringPlayback` is enabled.
@MainActor
public final class MacNowPlayingManager {
    public static let shared = MacNowPlayingManager()

    private weak var coordinator: MacPlayerCoordinator?
    private var commandsInstalled = false
    /// Holds a display-sleep activity assertion while `isActivelyPlaying && preventDisplaySleepDuringPlayback`.
    private var displaySleepActivity: NSObjectProtocol?
    private var displaySleepAssertionID: IOPMAssertionID = 0
    private var hasDisplaySleepAssertion: Bool = false

    private init() {}

    public func bind(to coordinator: MacPlayerCoordinator) {
        self.coordinator = coordinator
        installRemoteCommandsIfNeeded()
    }

    /// Holds (or releases) a display-sleep activity assertion while a video is actively playing
    /// and `preventDisplaySleepDuringPlayback` is enabled. Safe to call from any `@MainActor`
    /// context — no-ops when the toggle is off or nothing is playing.
    public func refreshDisplaySleepActivity() {
        guard let coordinator else { return }
        let shouldHold = coordinator.preventDisplaySleepDuringPlayback && coordinator.isActivelyPlaying
        if shouldHold {
            if displaySleepActivity == nil {
                displaySleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated],
                    reason: "SmartTube video playback"
                )
            }
            if !hasDisplaySleepAssertion {
                var assertionID: IOPMAssertionID = 0
                let result = IOPMAssertionCreateWithName(
                    kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    "SmartTube video playback" as CFString,
                    &assertionID
                )
                if result == kIOReturnSuccess {
                    displaySleepAssertionID = assertionID
                    hasDisplaySleepAssertion = true
                }
            }
        } else {
            if let activity = displaySleepActivity {
                ProcessInfo.processInfo.endActivity(activity)
                displaySleepActivity = nil
            }
            if hasDisplaySleepAssertion {
                IOPMAssertionRelease(displaySleepAssertionID)
                displaySleepAssertionID = 0
                hasDisplaySleepAssertion = false
            }
        }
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
            }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.coordinator?.togglePlayPause()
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
                    if coord.currentPlaybackTime > 4 || !coord.hasPreviousVideo {
                        coord.seek(to: 0)
                    } else {
                        coord.playPrevious()
                    }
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
            }
            return .success
        }

        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }
}

#endif