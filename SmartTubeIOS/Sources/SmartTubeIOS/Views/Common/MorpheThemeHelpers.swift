import SmartTubeIOSCore
import SwiftUI

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Morphe Color & Surface Theme Helpers

public struct MorpheColorPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let hex: String

    public var color: Color {
        Color(hex: hex) ?? .red
    }

    public static let presets: [MorpheColorPreset] = [
        MorpheColorPreset(id: "yt-crimson", name: "YouTube Crimson", hex: "#FF0033"),
        MorpheColorPreset(id: "morphe-violet", name: "Morphe Violet", hex: "#8B5CF6"),
        MorpheColorPreset(id: "cyber-cyan", name: "Cyber Cyan", hex: "#06B6D4"),
        MorpheColorPreset(id: "neon-emerald", name: "Emerald Pulse", hex: "#10B981"),
        MorpheColorPreset(id: "sunset-coral", name: "Sunset Coral", hex: "#F97316"),
        MorpheColorPreset(id: "sakura-rose", name: "Sakura Rose", hex: "#EC4899"),
        MorpheColorPreset(id: "electric-blue", name: "Electric Blue", hex: "#3B82F6"),
        MorpheColorPreset(id: "solar-amber", name: "Solar Gold", hex: "#F59E0B"),
    ]
}

extension Color {
    /// Creates a SwiftUI `Color` from a `#RRGGBB`, `RRGGBB`, or `#RGB` hex string.
    public init?(hex: String) {
        let raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        let normalized: String
        if raw.count == 3 {
            normalized = raw.map { "\($0)\($0)" }.joined()
        } else {
            normalized = raw
        }
        guard normalized.count == 6, let rgb = UInt64(normalized, radix: 16) else {
            return nil
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    /// Converts a `Color` to `#RRGGBB` using the platform color space.
    public func toHexString() -> String? {
        #if canImport(AppKit)
        guard let nsColor = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(min(max(nsColor.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(nsColor.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(nsColor.blueComponent, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
        #elseif canImport(UIKit)
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        let r = Int(round(min(max(red, 0), 1) * 255))
        let g = Int(round(min(max(green, 0), 1) * 255))
        let b = Int(round(min(max(blue, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
        #else
        return nil
        #endif
    }
}

extension AppSettings {
    /// Effective SwiftUI tint color accounting for custom hex or preset accent selection.
    public var effectiveTintColor: Color? {
        if useCustomAccentColor, let custom = Color(hex: customAccentHex) {
            return custom
        }
        return accentColor.color
    }

    /// Non-optional resolved accent color for custom pills, badges, and borders.
    public var resolvedAccentColor: Color {
        effectiveTintColor ?? Color.accentColor
    }

    /// Surface background color matching `surfaceStyle` when in Dark mode (or forced dark surfaces).
    public func surfaceBackground(for colorScheme: ColorScheme) -> Color? {
        switch surfaceStyle {
        case .defaultSurface:
            return nil
        case .oledBlack:
            return colorScheme == .light ? Color(red: 0.97, green: 0.97, blue: 0.98) : Color.black
        case .midnightBlue:
            return colorScheme == .light
                ? Color(red: 0.94, green: 0.96, blue: 0.99)
                : Color(red: 0.05, green: 0.07, blue: 0.13)
        case .warmCharcoal:
            return colorScheme == .light
                ? Color(red: 0.98, green: 0.96, blue: 0.94)
                : Color(red: 0.09, green: 0.08, blue: 0.07)
        case .amethystDark:
            return colorScheme == .light
                ? Color(red: 0.96, green: 0.94, blue: 0.99)
                : Color(red: 0.08, green: 0.05, blue: 0.14)
        case .crimsonObsidian:
            return colorScheme == .light
                ? Color(red: 0.99, green: 0.95, blue: 0.95)
                : Color(red: 0.10, green: 0.04, blue: 0.05)
        }
    }

    /// Elevated card surface background matching `surfaceStyle`.
    public func elevatedCardBackground(for colorScheme: ColorScheme) -> Color {
        switch surfaceStyle {
        case .defaultSurface:
            return Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.04)
        case .oledBlack:
            return colorScheme == .dark ? Color(white: 0.08) : Color.black.opacity(0.04)
        case .midnightBlue:
            return colorScheme == .dark ? Color(red: 0.09, green: 0.12, blue: 0.20) : Color.blue.opacity(0.05)
        case .warmCharcoal:
            return colorScheme == .dark ? Color(red: 0.14, green: 0.12, blue: 0.11) : Color.orange.opacity(0.05)
        case .amethystDark:
            return colorScheme == .dark ? Color(red: 0.13, green: 0.09, blue: 0.22) : Color.purple.opacity(0.05)
        case .crimsonObsidian:
            return colorScheme == .dark ? Color(red: 0.16, green: 0.07, blue: 0.09) : Color.red.opacity(0.05)
        }
    }

    /// Grid spacing driven by `uiDensity`.
    public var gridSpacing: CGFloat {
        switch uiDensity {
        case .compact: return 10
        case .comfortable: return 16
        case .spacious: return 22
        }
    }

    /// Thumbnail corner radius driven by `cardCornerStyle`.
    public var resolvedCornerRadius: CGFloat {
        CGFloat(cardCornerStyle.radius)
    }
}

extension AppSettings.SurfaceStyle {
    public var displayName: String { rawValue }
}

extension AppSettings.CardCornerStyle {
    public var displayName: String { rawValue }
}

extension AppSettings.UIDensity {
    public var displayName: String { rawValue }
}

extension AppSettings.WatchRightPanelTab {
    public var displayName: String { rawValue }
}
