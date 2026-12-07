import Foundation
import Testing

@testable import SmartTubeIOS

/// The Google player's quality rows show the tier AVPlayer is really decoding, not just the
/// request: stream picks are caps, so the stream can run below the selected tier (180p while
/// ramping toward 1080p) and the row used to advertise the request.
@MainActor
@Suite("Google player quality label")
struct MacQualityLabelTests {

    @Test("Unknown actual resolution falls back to the requested tier")
    func fallsBackToRequested() {
        #expect(MacGooglePlayerViewModel.formattedQualityLabel(requested: "Auto", selectedHeight: nil, actualHeight: nil) == "Auto")
        #expect(MacGooglePlayerViewModel.formattedQualityLabel(requested: "1080p HD", selectedHeight: 1080, actualHeight: nil) == "1080p HD")
        #expect(MacGooglePlayerViewModel.formattedQualityLabel(requested: "1080p HD", selectedHeight: 1080, actualHeight: 0) == "1080p HD")
    }

    @Test("Auto prefixes the rung actually playing")
    func autoShowsActual() {
        #expect(MacGooglePlayerViewModel.formattedQualityLabel(requested: "Auto", selectedHeight: 1080, actualHeight: 720) == "Auto · 720p")
    }

    @Test("Selected tier that is actually playing shows just the tier")
    func selectedTierReached() {
        #expect(MacGooglePlayerViewModel.formattedQualityLabel(requested: "1080p HD", selectedHeight: 1080, actualHeight: 1080) == "1080p HD")
    }

    @Test("Selected tier not reached yet shows both")
    func selectedTierNotReached() {
        #expect(
            MacGooglePlayerViewModel.formattedQualityLabel(requested: "1080p HD", selectedHeight: 1080, actualHeight: 180)
                == "1080p HD (now 180p)"
        )
    }
}
