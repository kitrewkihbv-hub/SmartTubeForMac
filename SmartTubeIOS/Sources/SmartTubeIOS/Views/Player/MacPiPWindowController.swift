#if os(macOS)
import AppKit
import AVKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacPiPWindowController

/// Native macOS floating Picture-in-Picture panel that stays above all windows and Spaces,
/// hosting either the live WKWebView TOS player or AVPlayer without interrupting playback.
@MainActor
final class MacPiPWindowController: NSObject, NSWindowDelegate {

    private var panel: NSPanel?
    private weak var coordinator: MacPlayerCoordinator?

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
            existing.orderFrontRegardless()
            return
        }

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pipWidth: CGFloat = 420
        let pipHeight: CGFloat = round(pipWidth * 9.0 / 16.0)
        let initialRect = NSRect(
            x: screenFrame.maxX - pipWidth - 28,
            y: screenFrame.minY + 28,
            width: pipWidth,
            height: pipHeight
        )

        let newPanel = NSPanel(
            contentRect: initialRect,
            styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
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
        newPanel.aspectRatio = NSSize(width: 16, height: 9)
        newPanel.minSize = NSSize(width: 280, height: 158)
        newPanel.maxSize = NSSize(width: 960, height: 540)
        newPanel.delegate = self

        let contentView = NSHostingView(rootView: MacPiPContentView(coordinator: coordinator))
        contentView.wantsLayer = true
        contentView.layer?.isOpaque = true
        contentView.layer?.backgroundColor = NSColor.black.cgColor
        newPanel.contentView = contentView
        newPanel.orderFrontRegardless()
        panel = newPanel
    }

    func close() {
        guard let activePanel = panel else { return }
        panel = nil
        activePanel.contentView = nil
        activePanel.orderOut(nil)
        activePanel.close()
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
        coordinator?.handlePiPWindowClosed()
    }
}

// MARK: - MacPiPContentView

private struct MacPiPContentView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    @State private var isHovering = false

    var body: some View {
        ZStack {
            Color.black

            if coordinator.isUsingTOSPlayer, let tosVM = coordinator.tosVM {
                YouTubeWebPlayerView(
                    webView: tosVM.webView,
                    reattachToken: coordinator.webViewReattachToken,
                    onWindowReady: { [weak tosVM] in
                        tosVM?.startIfNeededWhenWindowReady()
                    }
                )
            } else if let avVM = coordinator.avVM {
                PlayerNSLayerView(
                    player: avVM.player,
                    videoGravity: coordinator.videoGravityForCurrentSettings
                )
            }

            if isHovering {
                VStack(spacing: 0) {
                    // Top bar: title + restore / close buttons
                    HStack(spacing: 8) {
                        Image(systemName: "pip.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text(coordinator.displayTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            coordinator.restoreFromPiPToWatchPage()
                        } label: {
                            Image(systemName: "pip.exit")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Return to SmartTube Watch Page")

                        Button {
                            coordinator.stopAndClose()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Close Player")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0.75), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Spacer()

                    // Bottom transport bar
                    HStack(spacing: 18) {
                        Button {
                            coordinator.seekRelative(-10)
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.togglePlayPause()
                        } label: {
                            Image(systemName: coordinator.isActivelyPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.seekRelative(30)
                        } label: {
                            Image(systemName: "goforward.30")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                .transition(.opacity)
            }
        }
        .overlay(
            Rectangle()
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .ignoresSafeArea()
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
    }
}
#endif
