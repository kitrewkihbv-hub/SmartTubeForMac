#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MacBackgroundManager

/// Manages custom macOS app backgrounds (user-uploaded images from Finder + built-in
/// aesthetic Morphe aurora/nebula wallpapers) stored in `Application Support/SmartTube`.
@MainActor
public final class MacBackgroundManager {
    public static let shared = MacBackgroundManager()

    private var cachedCustomImage: NSImage?
    private var cachedToken: Int = -1

    private init() {}

    public var hasSavedCustomImage: Bool {
        FileManager.default.fileExists(atPath: Self.customWallpaperFileURL.path)
    }

    private static var customWallpaperFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("SmartTube/CustomBackground", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("custom-wallpaper.png")
    }

    /// Opens an `NSOpenPanel` so the user can choose any image file (`.png`, `.jpg`, `.heic`, `.webp`, etc.)
    /// as their custom app wallpaper. Returns `true` when saved.
    @discardableResult
    public func pickAndSaveCustomBackground() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose Custom SmartTube Background"
        panel.prompt = "Use Background"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .png, .jpeg, .heic, .tiff, .gif]

        guard panel.runModal() == .OK,
            let selectedURL = panel.url,
            let sourceImage = NSImage(contentsOf: selectedURL)
        else {
            return false
        }

        guard let pngData = Self.normalizedPNGData(from: sourceImage, maxDimension: 3840) else {
            return false
        }
        do {
            try pngData.write(to: Self.customWallpaperFileURL, options: .atomic)
            cachedCustomImage = NSImage(data: pngData)
            cachedToken = -1
            return true
        } catch {
            return false
        }
    }

    public func clearCustomBackground() {
        try? FileManager.default.removeItem(at: Self.customWallpaperFileURL)
        cachedCustomImage = nil
        cachedToken = -1
    }

    public func customBackgroundImage(token: Int) -> NSImage? {
        if let cachedCustomImage, cachedToken == token {
            return cachedCustomImage
        }
        guard FileManager.default.fileExists(atPath: Self.customWallpaperFileURL.path),
            let img = NSImage(contentsOf: Self.customWallpaperFileURL)
        else {
            cachedCustomImage = nil
            return nil
        }
        cachedCustomImage = img
        cachedToken = token
        return img
    }

    private static func normalizedPNGData(from image: NSImage, maxDimension: CGFloat) -> Data? {
        let srcSize = image.size
        guard srcSize.width > 0, srcSize.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(srcSize.width, srcSize.height))
        let targetW = max(1, Int(round(srcSize.width * scale)))
        let targetH = max(1, Int(round(srcSize.height * scale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: CGFloat(targetW), height: CGFloat(targetH)),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - MacAppBackgroundView

/// Edge-to-edge custom wallpaper or Morphe gradient canvas with user-configurable blur & dimming scrim.
public struct MacAppBackgroundView: View {
    public let settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    public init(settings: AppSettings) {
        self.settings = settings
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                wallpaperLayer(size: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: CGFloat(settings.macBackgroundBlur), opaque: true)
                    .clipped()

                // Readability scrim so text, cards, and metadata always remain crisp
                (colorScheme == .light ? Color.white : Color.black)
                    .opacity(settings.macBackgroundDimming)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func wallpaperLayer(size: CGSize) -> some View {
        switch settings.macBackgroundPreset {
        case .none:
            Color.clear

        case .customImage:
            if let nsImg = MacBackgroundManager.shared.customBackgroundImage(token: settings.macBackgroundImageToken) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
            } else {
                presetGradient(for: .midnightAurora)
            }

        default:
            presetGradient(for: settings.macBackgroundPreset)
        }
    }

    @ViewBuilder
    public static func previewSwatch(for preset: AppSettings.MacBackgroundPreset, token: Int) -> some View {
        switch preset {
        case .none:
            LinearGradient(
                colors: [Color(white: 0.16), Color(white: 0.09)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .customImage:
            if let nsImg = MacBackgroundManager.shared.customBackgroundImage(token: token) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: [Color(red: 0.22, green: 0.25, blue: 0.36), Color(red: 0.10, green: 0.11, blue: 0.17)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        default:
            MacAppBackgroundView(settings: {
                var s = AppSettings()
                s.macBackgroundPreset = preset
                s.macBackgroundDimming = 0.12
                return s
            }())
        }
    }

    private func presetGradient(for preset: AppSettings.MacBackgroundPreset) -> some View {
        ZStack {
            switch preset {
            case .midnightAurora:
                LinearGradient(
                    colors: [
                        Color(red: 0.04, green: 0.09, blue: 0.22),
                        Color(red: 0.07, green: 0.24, blue: 0.34),
                        Color(red: 0.16, green: 0.08, blue: 0.30),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.12, green: 0.78, blue: 0.68).opacity(0.42), .clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 540
                )

            case .crimsonNebula:
                LinearGradient(
                    colors: [
                        Color(red: 0.22, green: 0.03, blue: 0.09),
                        Color(red: 0.10, green: 0.04, blue: 0.16),
                        Color(red: 0.04, green: 0.04, blue: 0.08),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.95, green: 0.14, blue: 0.32).opacity(0.45), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 560
                )

            case .cyberOcean:
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.14, blue: 0.28),
                        Color(red: 0.04, green: 0.30, blue: 0.44),
                        Color(red: 0.02, green: 0.07, blue: 0.16),
                    ],
                    startPoint: .top,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.05, green: 0.72, blue: 0.95).opacity(0.40), .clear],
                    center: .bottomLeading,
                    startRadius: 20,
                    endRadius: 520
                )

            case .violetCosmos:
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.05, blue: 0.32),
                        Color(red: 0.08, green: 0.05, blue: 0.20),
                        Color(red: 0.26, green: 0.07, blue: 0.28),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.62, green: 0.28, blue: 0.98).opacity(0.44), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: 520
                )

            case .sunsetEmber:
                LinearGradient(
                    colors: [
                        Color(red: 0.30, green: 0.09, blue: 0.12),
                        Color(red: 0.22, green: 0.08, blue: 0.22),
                        Color(red: 0.07, green: 0.05, blue: 0.11),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.98, green: 0.45, blue: 0.14).opacity(0.42), .clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 540
                )

            case .none, .customImage:
                Color.clear
            }
        }
    }
}

// MARK: - Page Canvas Background Modifier

public extension View {
    /// Applies the user's custom macOS wallpaper (or solid Morphe surface theme when disabled)
    /// and hides opaque `ScrollView` / `List` container backgrounds when a wallpaper is active.
    func macPageCanvasBackground(_ settings: AppSettings, colorScheme: ColorScheme) -> some View {
        self
            .scrollContentBackground(settings.hasActiveMacBackground ? .hidden : .automatic)
            .background {
                if settings.hasActiveMacBackground {
                    MacAppBackgroundView(settings: settings)
                } else if let surface = settings.surfaceBackground(for: colorScheme) {
                    surface.ignoresSafeArea()
                }
            }
    }
}
#endif
