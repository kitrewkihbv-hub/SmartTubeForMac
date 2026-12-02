import Foundation
import SwiftUI
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

@Suite("Morphe Customization & Multi-Account Vault")
struct MorpheOverhaulTests {

    @Test("Morphe AppSettings properties round-trip via Codable")
    func morpheAppSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.useCustomAccentColor = true
        settings.customAccentHex = "#A855F7"
        settings.surfaceStyle = .oledBlack
        settings.cardCornerStyle = .extraRounded
        settings.uiDensity = .compact
        settings.macAutoGridColumns = false
        settings.macGridColumns = 5
        settings.hideChannelAvatarInFeed = true
        settings.hideViewCountInFeed = true
        settings.defaultTheaterMode = true
        settings.ambientModeEnabled = false
        settings.showLiveChatPanel = true
        settings.defaultRightPanelTab = .chat
        settings.showReturnDislikeEstimate = true
        settings.autoPiPOnNavigateAway = true
        settings.customPlaybackSpeedsEnabled = true

        #expect(settings.effectiveAvailableSpeeds.contains(3.0))
        #expect(settings.effectiveAvailableSpeeds.contains(4.0))

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.useCustomAccentColor == true)
        #expect(decoded.customAccentHex == "#A855F7")
        #expect(decoded.surfaceStyle == .oledBlack)
        #expect(decoded.cardCornerStyle == .extraRounded)
        #expect(decoded.uiDensity == .compact)
        #expect(decoded.macAutoGridColumns == false)
        #expect(decoded.macGridColumns == 5)
        #expect(decoded.hideChannelAvatarInFeed == true)
        #expect(decoded.hideViewCountInFeed == true)
        #expect(decoded.defaultTheaterMode == true)
        #expect(decoded.ambientModeEnabled == false)
        #expect(decoded.showLiveChatPanel == true)
        #expect(decoded.defaultRightPanelTab == .chat)
        #expect(decoded.showReturnDislikeEstimate == true)
        #expect(decoded.autoPiPOnNavigateAway == true)
        #expect(decoded.customPlaybackSpeedsEnabled == true)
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
            id: "gaia:12345",
            primaryName: "Alex Rivera",
            primaryAvatarURL: URL(string: "https://example.com/u.jpg"),
            activeName: "Morphe Tech",
            activeAvatarURL: URL(string: "https://example.com/avatar.jpg"),
            accessToken: "ya29.access",
            refreshToken: "1//refresh",
            tokenExpiry: Date(timeIntervalSince1970: 1_900_000_000),
            sapisid: "sapisid_val",
            gaiaId: "12345",
            activePageId: "10987654321",
            channels: [channel]
        )

        let encoded = try JSONEncoder().encode([account])
        let decoded = try JSONDecoder().decode([SavedAccount].self, from: encoded)

        #expect(decoded.count == 1)
        #expect(decoded[0].id == "gaia:12345")
        #expect(decoded[0].displayName == "Morphe Tech")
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
