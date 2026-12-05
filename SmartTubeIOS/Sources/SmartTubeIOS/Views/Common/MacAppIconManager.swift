#if os(macOS)
import AppKit
import SmartTubeIOSCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MacAppIconManager

/// Renders and applies custom macOS Dock & bundle icons at runtime, including built-in
/// Morphe squircle themes, live Accent-matched icons, and user-uploaded custom images.
@MainActor
public final class MacAppIconManager {
    public static let shared = MacAppIconManager()

    private var previewCache: [String: NSImage] = [:]

    private init() {}

    public var hasSavedCustomImage: Bool {
        FileManager.default.fileExists(atPath: Self.customIconFileURL.path)
    }

    /// Applies the selected app icon preset to the live macOS Dock and `.app` bundle.
    public func apply(settings: AppSettings) {
        let preset = settings.macAppIconPreset
        if preset == .defaultIcon {
            NSApplication.shared.applicationIconImage = nil
            _ = NSWorkspace.shared.setIcon(nil, forFile: Bundle.main.bundlePath, options: [])
            return
        }

        guard let icon = renderIcon(for: preset, settings: settings, pixelSize: 512) else {
            NSApplication.shared.applicationIconImage = nil
            return
        }
        NSApplication.shared.applicationIconImage = icon
        _ = NSWorkspace.shared.setIcon(icon, forFile: Bundle.main.bundlePath, options: [])
    }

    /// Opens an `NSOpenPanel` allowing the user to pick any image file (`.png`, `.jpg`, `.icns`, etc.)
    /// as their custom SmartTube app icon. Returns `true` if a valid image was imported.
    @discardableResult
    public func pickAndSaveCustomIcon() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose Custom SmartTube App Icon"
        panel.prompt = "Use Icon"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .icns, .png, .jpeg, .heic, .tiff]

        guard panel.runModal() == .OK,
            let selectedURL = panel.url,
            let sourceImage = NSImage(contentsOf: selectedURL)
        else {
            return false
        }

        guard let pngData = Self.normalizedPNGData(from: sourceImage, maxDimension: 1024) else {
            return false
        }
        do {
            try pngData.write(to: Self.customIconFileURL, options: .atomic)
            previewCache.removeAll()
            return true
        } catch {
            return false
        }
    }

    public func clearCustomIcon() {
        try? FileManager.default.removeItem(at: Self.customIconFileURL)
        previewCache.removeAll()
    }

    /// Returns a preview `NSImage` for the Settings icon grid and top-right brand badge.
    public func previewImage(for preset: AppSettings.MacAppIconPreset, settings: AppSettings) -> NSImage? {
        if preset == .defaultIcon {
            if let bundleIconName = Bundle.main.infoDictionary?["CFBundleIconFile"] as? String,
                let img = Bundle.main.image(forResource: bundleIconName)
            {
                return img
            }
            if let img = NSImage(named: NSImage.applicationIconName) {
                return img
            }
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 0.96, green: 0.12, blue: 0.22, alpha: 1),
                bottom: NSColor(calibratedRed: 0.58, green: 0.03, blue: 0.12, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.white.withAlphaComponent(0.16),
                pixelSize: 160
            )
        }

        let cacheKey = "\(preset.rawValue)|\(settings.resolvedAccentColor.toHexString() ?? "")|\(settings.customAppIconMaskSquircle)"
        if preset != .customImage, let cached = previewCache[cacheKey] {
            return cached
        }
        let rendered = renderIcon(for: preset, settings: settings, pixelSize: 160)
        if let rendered, preset != .customImage {
            previewCache[cacheKey] = rendered
        }
        return rendered
    }

    // MARK: - Eager Bitmap Squircle Icon Renderer (Swift 6 Strict-Concurrency Safe)

    private func renderIcon(
        for preset: AppSettings.MacAppIconPreset,
        settings: AppSettings,
        pixelSize: Int
    ) -> NSImage? {
        switch preset {
        case .defaultIcon:
            return nil

        case .crimsonStudio:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 1.0, green: 0.14, blue: 0.28, alpha: 1),
                bottom: NSColor(calibratedRed: 0.42, green: 0.02, blue: 0.10, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.black.withAlphaComponent(0.24),
                pixelSize: pixelSize
            )

        case .morpheViolet:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 0.64, green: 0.36, blue: 0.98, alpha: 1),
                bottom: NSColor(calibratedRed: 0.19, green: 0.07, blue: 0.44, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.white.withAlphaComponent(0.16),
                pixelSize: pixelSize
            )

        case .oledStealth:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 0.16, green: 0.16, blue: 0.19, alpha: 1),
                bottom: NSColor(calibratedRed: 0.03, green: 0.03, blue: 0.04, alpha: 1),
                glyphColor: NSColor(calibratedRed: 0.96, green: 0.22, blue: 0.34, alpha: 1),
                badgeTint: NSColor.white.withAlphaComponent(0.08),
                pixelSize: pixelSize
            )

        case .cyberNeon:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 0.04, green: 0.82, blue: 0.94, alpha: 1),
                bottom: NSColor(calibratedRed: 0.07, green: 0.12, blue: 0.36, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.white.withAlphaComponent(0.18),
                pixelSize: pixelSize
            )

        case .solarGold:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.20, alpha: 1),
                bottom: NSColor(calibratedRed: 0.78, green: 0.30, blue: 0.04, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.black.withAlphaComponent(0.22),
                pixelSize: pixelSize
            )

        case .emeraldPulse:
            return renderPaletteSquircle(
                top: NSColor(calibratedRed: 0.10, green: 0.84, blue: 0.56, alpha: 1),
                bottom: NSColor(calibratedRed: 0.03, green: 0.26, blue: 0.19, alpha: 1),
                glyphColor: .white,
                badgeTint: NSColor.black.withAlphaComponent(0.20),
                pixelSize: pixelSize
            )

        case .accentMatched:
            let base = NSColor(settings.resolvedAccentColor).usingColorSpace(.sRGB)
                ?? NSColor.systemPink
            let darker = NSColor(
                srgbRed: max(0, base.redComponent * 0.34),
                green: max(0, base.greenComponent * 0.34),
                blue: max(0, base.blueComponent * 0.38),
                alpha: 1
            )
            let lighter = NSColor(
                srgbRed: min(1, base.redComponent * 1.12 + 0.06),
                green: min(1, base.greenComponent * 1.12 + 0.06),
                blue: min(1, base.blueComponent * 1.12 + 0.06),
                alpha: 1
            )
            return renderPaletteSquircle(
                top: lighter,
                bottom: darker,
                glyphColor: .white,
                badgeTint: NSColor.black.withAlphaComponent(0.22),
                pixelSize: pixelSize
            )

        case .customImage:
            guard let rawImage = NSImage(contentsOf: Self.customIconFileURL) else {
                return nil
            }
            if !settings.customAppIconMaskSquircle {
                return rawImage
            }
            return renderCustomSquircle(source: rawImage, pixelSize: pixelSize)
        }
    }

    private func renderIntoBitmap(pixelSize: Int, drawBlock: (NSRect, CGContext) -> Void) -> NSImage? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        if let nsCtx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = nsCtx
            let rect = NSRect(x: 0, y: 0, width: CGFloat(pixelSize), height: CGFloat(pixelSize))
            drawBlock(rect, nsCtx.cgContext)
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: pixelSize, height: pixelSize))
        out.addRepresentation(rep)
        return out
    }

    private func renderPaletteSquircle(
        top: NSColor,
        bottom: NSColor,
        glyphColor: NSColor,
        badgeTint: NSColor,
        pixelSize: Int
    ) -> NSImage? {
        renderIntoBitmap(pixelSize: pixelSize) { rect, ctx in
            let inset = rect.width * 0.095
            let bodyRect = rect.insetBy(dx: inset, dy: inset)
            let radius = bodyRect.width * 0.225
            let squircle = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)

            ctx.saveGState()
            let dropShadow = NSShadow()
            dropShadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
            dropShadow.shadowOffset = NSSize(width: 0, height: -rect.height * 0.02)
            dropShadow.shadowBlurRadius = rect.width * 0.045
            dropShadow.set()
            bottom.setFill()
            squircle.fill()
            ctx.restoreGState()

            ctx.saveGState()
            squircle.addClip()
            if let gradient = NSGradient(starting: top, ending: bottom) {
                gradient.draw(in: bodyRect, angle: -55)
            }

            let glowRect = NSRect(
                x: bodyRect.minX - bodyRect.width * 0.1,
                y: bodyRect.midY,
                width: bodyRect.width * 1.2,
                height: bodyRect.height * 0.75
            )
            NSColor.white.withAlphaComponent(0.11).setFill()
            NSBezierPath(ovalIn: glowRect).fill()

            let cardW = bodyRect.width * 0.58
            let cardH = bodyRect.height * 0.42
            let cardRect = NSRect(
                x: bodyRect.midX - cardW / 2,
                y: bodyRect.midY - cardH / 2,
                width: cardW,
                height: cardH
            )
            let cardPath = NSBezierPath(
                roundedRect: cardRect,
                xRadius: cardH * 0.28,
                yRadius: cardH * 0.28
            )
            badgeTint.setFill()
            cardPath.fill()
            NSColor.white.withAlphaComponent(0.22).setStroke()
            cardPath.lineWidth = max(1.2, rect.width * 0.005)
            cardPath.stroke()

            let triH = cardH * 0.48
            let triW = triH * 0.88
            let cx = bodyRect.midX + triW * 0.07
            let cy = bodyRect.midY
            let playPath = NSBezierPath()
            playPath.move(to: NSPoint(x: cx - triW * 0.48, y: cy + triH * 0.5))
            playPath.line(to: NSPoint(x: cx - triW * 0.48, y: cy - triH * 0.5))
            playPath.line(to: NSPoint(x: cx + triW * 0.52, y: cy))
            playPath.close()

            glyphColor.setFill()
            playPath.fill()

            let borderPath = NSBezierPath(
                roundedRect: bodyRect.insetBy(dx: 1, dy: 1),
                xRadius: radius,
                yRadius: radius
            )
            NSColor.white.withAlphaComponent(0.22).setStroke()
            borderPath.lineWidth = max(1.2, rect.width * 0.006)
            borderPath.stroke()
            ctx.restoreGState()
        }
    }

    private func renderCustomSquircle(source: NSImage, pixelSize: Int) -> NSImage? {
        renderIntoBitmap(pixelSize: pixelSize) { rect, ctx in
            let inset = rect.width * 0.095
            let bodyRect = rect.insetBy(dx: inset, dy: inset)
            let radius = bodyRect.width * 0.225
            let squircle = NSBezierPath(roundedRect: bodyRect, xRadius: radius, yRadius: radius)

            ctx.saveGState()
            let dropShadow = NSShadow()
            dropShadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
            dropShadow.shadowOffset = NSSize(width: 0, height: -rect.height * 0.02)
            dropShadow.shadowBlurRadius = rect.width * 0.04
            dropShadow.set()
            NSColor.black.setFill()
            squircle.fill()
            ctx.restoreGState()

            ctx.saveGState()
            squircle.addClip()
            let srcSize = source.size
            if srcSize.width > 0 && srcSize.height > 0 {
                let scale = max(bodyRect.width / srcSize.width, bodyRect.height / srcSize.height)
                let drawW = srcSize.width * scale
                let drawH = srcSize.height * scale
                let drawRect = NSRect(
                    x: bodyRect.midX - drawW / 2,
                    y: bodyRect.midY - drawH / 2,
                    width: drawW,
                    height: drawH
                )
                source.draw(
                    in: drawRect,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0
                )
            }
            NSColor.white.withAlphaComponent(0.18).setStroke()
            squircle.lineWidth = max(1.2, rect.width * 0.005)
            squircle.stroke()
            ctx.restoreGState()
        }
    }

    private static var customIconFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("SmartTube", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("custom_app_icon.png")
    }

    private static func normalizedPNGData(from image: NSImage, maxDimension: CGFloat) -> Data? {
        let orig = image.size
        guard orig.width > 0, orig.height > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(orig.width, orig.height))
        let targetW = max(64, Int((orig.width * scale).rounded()))
        let targetH = max(64, Int((orig.height * scale).rounded()))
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
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(
            in: NSRect(x: 0, y: 0, width: targetW, height: targetH),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
