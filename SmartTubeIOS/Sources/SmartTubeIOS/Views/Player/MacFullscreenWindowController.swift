#if os(macOS)
import AppKit
import AVFoundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacFullscreenWindowController

/// Instant, zero-glitch borderless macOS Cinema Fullscreen window controller.
///
/// Avoids AppKit's `NSToolbarFullScreenWindow` + `WKFullScreenWindow` Space race
/// (which caused empty black Spaces showing desktop widgets or blank `WKWebView` surfaces
/// upon exit) by presenting an opaque-black `NSWindow` at `targetScreen.frame` with
/// `[.autoHideMenuBar, .autoHideDock]`, matching IINA / mpv's rock-solid fullscreen engine.
@MainActor
final class MacFullscreenWindowController: NSObject, NSWindowDelegate {

    private var window: CinemaFullscreenNSWindow?
    private weak var coordinator: MacPlayerCoordinator?
    private var screenObserver: NSObjectProtocol?
    private var escKeyMonitor: Any?

    init(coordinator: MacPlayerCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func show(over anchorWindow: NSWindow?) {
        guard let coordinator else { return }
        let screen = anchorWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)

        if let existing = window {
            existing.setFrame(screenFrame, display: true)
            NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let fsWin = CinemaFullscreenNSWindow(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        fsWin.isReleasedWhenClosed = false
        fsWin.isOpaque = true
        fsWin.backgroundColor = .black
        fsWin.hasShadow = false
        fsWin.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        fsWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        fsWin.delegate = self
        fsWin.onEscape = { [weak coordinator] in
            coordinator?.exitTrueFullscreen()
        }

        let hosting = NSHostingView(
            rootView: MacFullscreenContentView(coordinator: coordinator)
        )
        hosting.wantsLayer = true
        hosting.layer?.isOpaque = true
        hosting.layer?.backgroundColor = NSColor.black.cgColor
        fsWin.contentView = hosting

        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        fsWin.setFrame(screenFrame, display: true)
        fsWin.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window = fsWin

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let win = self.window else { return }
                if let scr = win.screen ?? NSScreen.main {
                    win.setFrame(scr.frame, display: true)
                }
            }
        }

        escKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator] event in
            if event.keyCode == 53 { // Escape
                coordinator?.exitTrueFullscreen()
                return nil
            }
            return event
        }
    }

    func close() {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        if let mon = escKeyMonitor {
            NSEvent.removeMonitor(mon)
            escKeyMonitor = nil
        }
        NSApp.presentationOptions = []
        guard let activeWindow = window else { return }
        window = nil
        activeWindow.contentView = nil
        activeWindow.orderOut(nil)
        activeWindow.close()
    }
}

private final class CinemaFullscreenNSWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private struct MacFullscreenContentView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    @State private var showTopCornerControls = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            ZStack {
                if coordinator.isUsingTOSPlayer, let tosVM = coordinator.tosVM {
                    YouTubeWebPlayerView(
                        webView: tosVM.webView,
                        reattachToken: coordinator.webViewReattachToken,
                        onWindowReady: { [weak tosVM] in
                            tosVM?.startIfNeededWhenWindowReady()
                        }
                    )
                    .id("fs-tos-\(tosVM.videoId)")
                } else if let googleVM = coordinator.googleVM {
                    MacGooglePlayerView(
                        vm: googleVM,
                        videoGravity: coordinator.videoGravityForCurrentSettings,
                        isFullscreen: true
                    )
                    .id("fs-google-\(googleVM.videoId)")
                } else if let avVM = coordinator.avVM {
                    PlayerNSLayerView(
                        player: avVM.player,
                        videoGravity: coordinator.videoGravityForCurrentSettings
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()

            // Subtle top-right hover zone for Exit Fullscreen & PiP
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: 260, height: 60)
                    .contentShape(Rectangle())

                if showTopCornerControls {
                    HStack(spacing: 8) {
                        Button {
                            coordinator.togglePiP()
                        } label: {
                            Label("PiP", systemImage: "pip.enter")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.black.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.exitTrueFullscreen()
                        } label: {
                            Label("Exit Fullscreen", systemImage: "arrow.down.right.and.arrow.up.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.black.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 16)
                    .padding(.trailing, 20)
                    .transition(.opacity)
                }
            }
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.15)) {
                    showTopCornerControls = hovering
                }
            }
        }
        .ignoresSafeArea()
    }
}
#endif
