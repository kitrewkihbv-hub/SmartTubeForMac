import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

@Suite("Morphe Customization & Multi-Account Vault")
struct MorpheOverhaulTests {

    @Test("Morphe AppSettings properties round-trip and clamp macGridColumns")
    func morpheAppSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.useCustomAccentHex = true
        settings.customAccentHex = "#A855F7"
        settings.surfaceStyle = .oledBlack
        settings.cardCornerStyle = .extraRounded
        settings.uiDensity = .compact
        settings.macGridColumns = 99  // must clamp to 6
        settings.hideChannelAvatarsInFeed = true
        settings.hideViewCountInFeed = true
        settings.defaultTheaterMode = true
        settings.ambientModeEnabled = false
        settings.showLiveChatPanel = true
        settings.defaultRightPanelTab = .chat
        settings.showReturnDislikeEstimate = true
        settings.autoPiPOnNavigateAway = true
        settings.enableExtendedPlaybackSpeeds = true

        #expect(settings.macGridColumns == 6)
        #expect(settings.effectiveAvailableSpeeds.contains(3.0))
        #expect(settings.effectiveAvailableSpeeds.contains(4.0))

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.useCustomAccentHex == true)
        #expect(decoded.customAccentHex == "#A855F7")
        #expect(decoded.surfaceStyle == .oledBlack)
        #expect(decoded.cardCornerStyle == .extraRounded)
        #expect(decoded.uiDensity == .compact)
        #expect(decoded.macGridColumns == 6)
        #expect(decoded.hideChannelAvatarsInFeed == true)
        #expect(decoded.hideViewCountInFeed == true)
        #expect(decoded.defaultTheaterMode == true)
        #expect(decoded.ambientModeEnabled == false)
        #expect(decoded.showLiveChatPanel == true)
        #expect(decoded.defaultRightPanelTab == .chat)
        #expect(decoded.showReturnDislikeEstimate == true)
        #expect(decoded.autoPiPOnNavigateAway == true)
        #expect(decoded.enableExtendedPlaybackSpeeds == true)
    }

    @Test("SavedAccount Codable preserves credentials and Brand channels")
    func savedAccountCodableRoundTrip() throws {
        let channel = YouTubeChannel(
            pageId: "10987654321",
            name: "Morphe Tech",
            handle: "@morphetech",
            avatarURL: URL(string: "https://example.com/avatar.jpg")
        )
        let account = SavedAccount(
            id: "user@example.com",
            displayName: "Alex Rivera",
            email: "user@example.com",
            avatarURLString: "https://example.com/u.jpg",
            accessToken: "ya29.access",
            refreshToken: "1//refresh",
            expiryDate: Date(timeIntervalSince1970: 1_900_000_000),
            sapisid: "sapisid_val",
            activePageId: "10987654321",
            channels: [channel]
        )

        let encoded = try JSONEncoder().encode([account])
        let decoded = try JSONDecoder().decode([SavedAccount].self, from: encoded)

        #expect(decoded.count == 1)
        #expect(decoded[0].id == "user@example.com")
        #expect(decoded[0].displayName == "Alex Rivera")
        #expect(decoded[0].refreshToken == "1//refresh")
        #expect(decoded[0].activePageId == "10987654321")
        #expect(decoded[0].channels.first?.handle == "@morphetech")
    }

    @Test("Hex color parser supports 6-digit and 3-digit hex strings")
    func hexColorParsing() {
        #expect(Color(hex: "#FF0033") != nil)
        #expect(Color(hex: "38BDF8") != nil)
        #expect(Color(hex: "#F03") != nil)
        #expect(Color(hex: "not-a-color") == nil)
    }
}
