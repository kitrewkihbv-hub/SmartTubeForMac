#if os(macOS)
import AppKit
import Foundation
import SmartTubeIOSCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MacBackgroundManager

/// Manages custom app backgrounds and Morphe wallpaper presets for macOS.
/// Persists uploaded images to the Application Support directory.
@MainActor
public final class MacBackgroundManager: ObservableObject {
    public static let shared = MacBackgroundManager()

    private let fileManager = FileManager.default
    private let supportDir: URL

    private init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("com.void.smarttube.app", isDirectory: true)
        self.supportDir = support
        try? fileManager.createDirectory(at: support, withIntermediateDirectories: true)
    }

    /// URL of the persisted custom background PNG, if any.
    public var customImageURL: URL? {
        supportDir.appendingPathComponent("custom_background.png")
    }

    /// `true` when a custom image has been saved to disk.
    public var hasSavedCustomImage: Bool {
        guard let url = customImageURL else { return false }
        return fileManager.fileExists(atPath: url.path)
    }

    /// Opens an Finder panel for the user to pick an image, saves it as PNG,
    /// and increments the token so views re-render. Returns `true` on success.
    public func pickAndSaveCustomBackground() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Set Background"

        let result = panel.runModal()
        guard result == .OK, let url = panel.url else { return false }

        do {
            let data = try Data(contentsOf: url)
            guard let nsImage = NSImage(data: data),
                let tiff = nsImage.tiffRepresentation,
                let bitmap = NSBitmapImageRep(data: tiff),
                let pngData = bitmap.representation(using: .png, properties: [:])
            else { return false }
            try pngData.write(to: customImageURL!, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Removes the persisted custom background image.
    public func clearCustomBackground() {
        guard let url = customImageURL else { return }
        try? fileManager.removeItem(at: url)
    }
}

// MARK: - MacAppBackgroundView

/// Renders the app background: either a solid surface color (when no active
/// background) or a Morphe preset / custom image with dimming and blur.
public struct MacAppBackgroundView: View {
    public let preset: AppSettings.MacBackgroundPreset
    public let dimming: Double
    public let blur: Double
    public let imageToken: Int

    @Environment(\.colorScheme) private var colorScheme

    public init(preset: AppSettings.MacBackgroundPreset, dimming: Double, blur: Double, imageToken: Int) {
        self.preset = preset
        self.dimming = dimming
        self.blur = blur
        self.imageToken = imageToken
    }

    public var body: some View {
        Group {
            if preset == .none {
                Color.clear
            } else if preset == .customImage, MacBackgroundManager.shared.hasSavedCustomImage {
                customImageView
            } else {
                presetView
            }
        }
    }

    private var customImageView: some View {
        // scaledToFill draws beyond its proposed bounds unless explicitly clipped.
        // Keep the wallpaper's intrinsic image size out of the page's layout.
        GeometryReader { geometry in
            if let url = MacBackgroundManager.shared.customImageURL,
                let image = NSImage(contentsOf: url)
            {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .overlay(Color.black.opacity(dimming))
                    .blur(radius: blur)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }

    private var presetView: some View {
        ZStack {
            presetColor
                .overlay(Color.black.opacity(dimming))
                .blur(radius: blur)
        }
    }

    private var presetColor: Color {
        switch preset {
        case .none: return Color.clear
        case .midnightAurora: return Color(red: 0.05, green: 0.08, blue: 0.15)
        case .midnightIndigo: return Color(red: 0.10, green: 0.05, blue: 0.20)
        case .crimsonDusk: return Color(red: 0.20, green: 0.05, blue: 0.10)
        case .emeraldForest: return Color(red: 0.05, green: 0.20, blue: 0.10)
        case .deepOcean: return Color(red: 0.05, green: 0.10, blue: 0.20)
        case .customImage: return Color.clear
        }
    }

    /// A small preview swatch used in the settings card.
    public static func previewSwatch(for preset: AppSettings.MacBackgroundPreset, token: Int) -> some View {
        Group {
            if preset == .customImage, MacBackgroundManager.shared.hasSavedCustomImage {
                Image(nsImage: NSImage(contentsOf: MacBackgroundManager.shared.customImageURL!)!)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(previewColor(for: preset))
            }
        }
        .frame(width: 56, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
    }

    private static func previewColor(for preset: AppSettings.MacBackgroundPreset) -> Color {
        switch preset {
        case .none: return Color.primary.opacity(0.05)
        case .midnightAurora: return Color(red: 0.05, green: 0.08, blue: 0.15)
        case .midnightIndigo: return Color(red: 0.10, green: 0.05, blue: 0.20)
        case .crimsonDusk: return Color(red: 0.20, green: 0.05, blue: 0.10)
        case .emeraldForest: return Color(red: 0.05, green: 0.20, blue: 0.10)
        case .deepOcean: return Color(red: 0.05, green: 0.10, blue: 0.20)
        case .customImage: return Color.primary.opacity(0.05)
        }
    }
}

// MARK: - .macPageCanvasBackground view modifier

/// Applies the active macOS background (or solid surface when none) to a view.
public struct MacPageCanvasBackgroundModifier: ViewModifier {
    public let settings: AppSettings
    public let colorScheme: ColorScheme

    public func body(content: Content) -> some View {
        if settings.hasActiveMacBackground {
            content.background(
                MacAppBackgroundView(
                    preset: settings.macBackgroundPreset,
                    dimming: settings.macBackgroundDimming,
                    blur: settings.macBackgroundBlur,
                    imageToken: settings.macBackgroundImageToken
                )
            )
        } else {
            content.background(settings.surfaceBackground(for: colorScheme))
        }
    }
}

public extension View {
    /// Applies the macOS page canvas background — custom wallpaper or preset when
    /// `hasActiveMacBackground` is true, otherwise the solid surface color.
    func macPageCanvasBackground(_ settings: AppSettings, colorScheme: ColorScheme) -> some View {
        modifier(MacPageCanvasBackgroundModifier(settings: settings, colorScheme: colorScheme))
    }
}

#endif