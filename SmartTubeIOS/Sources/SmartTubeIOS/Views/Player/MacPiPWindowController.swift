#if os(macOS)
import AppKit
import AVKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacPiPWindowController

/// Always-on-top, freely movable & resizable SmartTube App Picture-in-Picture window on macOS.
/// Hosts the live WKWebView (YouTube Embed) or AVPlayer (Direct Stream) with a dedicated
/// native AppKit drag bar, 4-edge/corner resizing, bottom-right resize grip, and S/M/L presets.
@MainActor
final class MacPiPWindowController: NSObject, NSWindowDelegate {

    private var panel: NSPanel?
    private weak var coordinator: MacPlayerCoordinator?

    private static let frameSaveKey = "com.smarttube.macPiPWindowFrame.v2"

    init(coordinator: MacPlayerCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func show() {
        guard let coordinator else { return }
        if let existing = panel {
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultWidth: CGFloat = 440
        let defaultHeight: CGFloat = round(defaultWidth * 9.0 / 16.0) + 28
        let defaultRect = NSRect(
            x: screenFrame.maxX - defaultWidth - 28,
            y: screenFrame.minY + 28,
            width: defaultWidth,
            height: defaultHeight
        )
        let initialRect = Self.restoredFrame(within: screenFrame) ?? defaultRect

        let newPanel = NSPanel(
            contentRect: initialRect,
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.hidesOnDeactivate = false
        // Keep the PiP window 100% opaque with a black backing buffer and NO SwiftUI clipShape:
        // transparent borderless windows or offscreen alpha masks blank WebKit's hardware
        // cross-process <video> IOSurface plane to solid black on macOS WindowServer.
        newPanel.isOpaque = true
        newPanel.backgroundColor = .black
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.standardWindowButton(.closeButton)?.isHidden = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.hasShadow = true
        newPanel.isMovableByWindowBackground = true
        newPanel.minSize = NSSize(width: 260, height: 174)
        newPanel.maxSize = NSSize(width: 2560, height: 1480)
        newPanel.delegate = self

        let contentView = NSHostingView(
            rootView: MacPiPContentView(
                coordinator: coordinator,
                onApplyPresetWidth: { [weak self] targetWidth in
                    self?.applyPresetSize(width: targetWidth)
                }
            )
        )
        contentView.sizingOptions = []
        contentView.wantsLayer = true
        contentView.layer?.isOpaque = true
        contentView.layer?.backgroundColor = NSColor.black.cgColor
        newPanel.contentView = contentView
        newPanel.orderFrontRegardless()
        panel = newPanel
    }

    func applyPresetSize(width: CGFloat) {
        guard let panel else { return }
        let height = round(width * 9.0 / 16.0) + 28
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = NSSize(width: width, height: height)
        frame.origin.y = topY - height
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = min(max(visible.minX, frame.origin.x), max(visible.minX, visible.maxX - frame.width))
            frame.origin.y = min(max(visible.minY, frame.origin.y), max(visible.minY, visible.maxY - frame.height))
        }
        panel.setFrame(frame, display: true, animate: true)
        Self.persistFrame(frame)
    }

    func close() {
        guard let activePanel = panel else { return }
        Self.persistFrame(activePanel.frame)
        panel = nil
        activePanel.contentView = nil
        activePanel.orderOut(nil)
        activePanel.close()
    }

    func windowDidMove(_ notification: Notification) {
        if let panel {
            Self.persistFrame(panel.frame)
        }
    }

    func windowDidResize(_ notification: Notification) {
        if let panel {
            Self.persistFrame(panel.frame)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let panel {
            Self.persistFrame(panel.frame)
        }
        panel = nil
        coordinator?.handlePiPWindowClosed()
    }

    private static func persistFrame(_ rect: NSRect) {
        guard rect.width >= 240, rect.height >= 160 else { return }
        UserDefaults.standard.set(NSStringFromRect(rect), forKey: frameSaveKey)
    }

    private static func restoredFrame(within visibleFrame: NSRect) -> NSRect? {
        guard let raw = UserDefaults.standard.string(forKey: frameSaveKey) else { return nil }
        var rect = NSRectFromString(raw)
        guard rect.width >= 260, rect.height >= 174 else { return nil }
        rect.size.width = min(rect.size.width, visibleFrame.width - 20)
        rect.size.height = min(rect.size.height, visibleFrame.height - 20)
        rect.origin.x = min(max(visibleFrame.minX, rect.origin.x), max(visibleFrame.minX, visibleFrame.maxX - rect.width))
        rect.origin.y = min(max(visibleFrame.minY, rect.origin.y), max(visibleFrame.minY, visibleFrame.maxY - rect.height))
        return rect
    }
}

// MARK: - AppKit Native Window Drag Bar & Bottom-Right Resize Grip

/// Real AppKit NSView that initiates OS-level `window.performDrag(with: event)` on mouseDown
/// so dragging the PiP header bar moves the window smoothly across all displays and Spaces.
private struct PiPWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> _DragNSView {
        _DragNSView()
    }

    func updateNSView(_ nsView: _DragNSView, context: Context) {}

    final class _DragNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.push()
            window?.performDrag(with: event)
            NSCursor.pop()
        }
    }
}

/// Interactive bottom-right corner grip that resizes the PiP window smoothly by dragging,
/// even if WebKit is underneath the rest of the video area.
private struct PiPWindowResizeCorner: NSViewRepresentable {
    func makeNSView(context: Context) -> _ResizeNSView {
        _ResizeNSView()
    }

    func updateNSView(_ nsView: _ResizeNSView, context: Context) {}

    final class _ResizeNSView: NSView {
        private var startMouseScreen: NSPoint = .zero
        private var startFrame: NSRect = .zero

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            guard let win = window else { return }
            startMouseScreen = NSEvent.mouseLocation
            startFrame = win.frame
        }

        override func mouseDragged(with event: NSEvent) {
            guard let win = window else { return }
            let cur = NSEvent.mouseLocation
            let dx = cur.x - startMouseScreen.x
            let dy = cur.y - startMouseScreen.y
            let newW = max(win.minSize.width, min(win.maxSize.width, startFrame.width + dx))
            let newH = max(win.minSize.height, min(win.maxSize.height, startFrame.height - dy))
            let newOriginY = startFrame.maxY - newH
            let updated = NSRect(x: startFrame.origin.x, y: newOriginY, width: newW, height: newH)
            win.setFrame(updated, display: false)
        }
    }
}

// MARK: - MacPiPContentView

private struct MacPiPContentView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    let onApplyPresetWidth: (CGFloat) -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            // Always-accessible 28pt native drag & control header bar above WKWebView
            ZStack {
                Color(red: 0.09, green: 0.09, blue: 0.11)
                PiPWindowDragArea()

                HStack(spacing: 7) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .allowsHitTesting(false)

                    Text(coordinator.displayTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .allowsHitTesting(false)

                    Spacer(minLength: 6)

                    // Quick S / M / L window size presets
                    HStack(spacing: 3) {
                        presetSizeButton("S", width: 340)
                        presetSizeButton("M", width: 460)
                        presetSizeButton("L", width: 640)
                    }

                    Button {
                        coordinator.restoreFromPiPToWatchPage()
                    } label: {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 20)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Return to SmartTube Watch Page")

                    Button {
                        coordinator.stopAndClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 20)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help("Close PiP Player")
                }
                .padding(.horizontal, 8)
            }
            .frame(height: 28)

            // Live 16:9 video stage (unclipped opaque surface so WKWebView IOSurface stays live)
            ZStack(alignment: .bottomTrailing) {
                Color.black

                if coordinator.isUsingTOSPlayer, let tosVM = coordinator.tosVM {
                    YouTubeWebPlayerView(
                        webView: tosVM.webView,
                        reattachToken: coordinator.webViewReattachToken,
                        onWindowReady: { [weak tosVM] in
                            tosVM?.startIfNeededWhenWindowReady()
                        }
                    )
                } else if let googleVM = coordinator.googleVM {
                    PlayerNSLayerView(
                        player: googleVM.player,
                        videoGravity: coordinator.videoGravityForCurrentSettings
                    )
                } else if let avVM = coordinator.avVM {
                    PlayerNSLayerView(
                        player: avVM.player,
                        videoGravity: coordinator.videoGravityForCurrentSettings
                    )
                }

                if isHovering {
                    VStack {
                        Spacer()
                        HStack(spacing: 16) {
                            Button {
                                coordinator.seekRelative(-10)
                            } label: {
                                Image(systemName: "gobackward.10")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                coordinator.togglePlayPause()
                            } label: {
                                Image(systemName: coordinator.isActivelyPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                coordinator.seekRelative(30)
                            } label: {
                                Image(systemName: "goforward.30")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)

                            if coordinator.hasNextVideo {
                                Button {
                                    coordinator.playNext()
                                } label: {
                                    Image(systemName: "forward.end.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.bottom, 10)
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                }

                // Bottom-right interactive resize corner handle
                ZStack {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .rotationEffect(.degrees(90))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(isHovering ? 0.75 : 0.30))
                        .allowsHitTesting(false)
                    PiPWindowResizeCorner()
                }
                .frame(width: 20, height: 20)
                .background(.black.opacity(isHovering ? 0.55 : 0.01))
                .help("Drag corner to resize PiP window")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(2)
        .background(Color(red: 0.12, green: 0.12, blue: 0.14))
        .overlay(
            Rectangle()
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .ignoresSafeArea()
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private func presetSizeButton(_ label: String, width: CGFloat) -> some View {
        Button {
            onApplyPresetWidth(width)
        } label: {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 18, height: 18)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("Resize PiP (\(Int(width))pt wide)")
    }
}
#endif
