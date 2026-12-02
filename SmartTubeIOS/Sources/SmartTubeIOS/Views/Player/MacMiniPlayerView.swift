#if os(macOS)
import AVKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacMiniPlayerView

/// Movable floating Mini-Player card on macOS so playback continues seamlessly
/// while browsing feeds, searching, or adjusting Morphe settings.
struct MacMiniPlayerView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    var isCustomPositioned: Bool = false
    var onDragChanged: ((CGSize) -> Void)? = nil
    var onDragEnded: ((CGSize) -> Void)? = nil
    var onResetPosition: (() -> Void)? = nil

    @Environment(SettingsStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    @State private var isHovered = false
    @State private var isDragging = false

    private var dockCardColor: Color {
        colorScheme == .dark
            ? Color(red: 0.13, green: 0.13, blue: 0.15)
            : Color(red: 0.94, green: 0.94, blue: 0.96)
    }

    private var videoCornerRadius: CGFloat {
        switch store.settings.cardCornerStyle {
        case .sharp: return 0
        case .rounded: return 12
        case .extraRounded: return 20
        }
    }

    private var outerCardRadius: CGFloat {
        switch store.settings.cardCornerStyle {
        case .sharp: return 4
        case .rounded: return 18
        case .extraRounded: return 26
        }
    }

    private var cardDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                isDragging = true
                onDragChanged?(value.translation)
            }
            .onEnded { value in
                isDragging = false
                onDragEnded?(value.translation)
            }
    }

    var body: some View {
        VStack(spacing: 4) {
            // Dedicated top drag grip bar — always reachable above WKWebView so you can
            // freely drag the Mini-Player anywhere in the window (double-click to snap back).
            HStack(spacing: 6) {
                Capsule()
                    .fill(Color.primary.opacity(isHovered || isDragging ? 0.38 : 0.20))
                    .frame(width: 38, height: 4)

                if isHovered && isCustomPositioned {
                    Button {
                        onResetPosition?()
                    } label: {
                        Text("Reset")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Snap Mini-Player back to bottom-right corner")
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 12)
            .contentShape(Rectangle())
            .gesture(cardDragGesture)
            .onTapGesture(count: 2) {
                onResetPosition?()
            }
            .help("Drag anywhere in the window · Double-click to reset position")

            ZStack {
                Color.black

                if coordinator.isPiPActive {
                    VStack(spacing: 6) {
                        Image(systemName: "pip.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.8))
                        Text("Active in App PiP Window")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                } else if coordinator.isUsingTOSPlayer, let tosVM = coordinator.tosVM {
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
                        videoGravity: store.settings.videoGravityMode.avGravity,
                        onLayerReady: { layer in
                            coordinator.attachAVPlayerLayer(layer)
                        }
                    )
                }

                if isHovered {
                    HStack(spacing: 8) {
                        Button {
                            coordinator.expandToWatchPage()
                        } label: {
                            Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if store.settings.pipEnabled {
                            Button {
                                coordinator.togglePiP()
                            } label: {
                                Image(systemName: coordinator.isAnyPiPActive ? "pip.exit" : "pip.enter")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(7)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open macOS Native System PiP") {
                                    coordinator.togglePiP(preferredMode: .systemPiP)
                                }
                                Button("Open SmartTube App PiP Window") {
                                    coordinator.togglePiP(preferredMode: .appFloatingWindow)
                                }
                            }
                            .help("Picture-in-Picture (\(store.settings.macPiPMode.rawValue)) — Right-click for mode")
                        }

                        Spacer()
                            .frame(maxWidth: .infinity, maxHeight: 32)
                            .contentShape(Rectangle())
                            .gesture(cardDragGesture)

                        Button {
                            coordinator.stopAndClose()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(7)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Close Mini-Player")
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(
                        LinearGradient(
                            colors: [.black.opacity(0.65), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                        .allowsHitTesting(false)
                    )
                }

                // Visually rounds the 4 corners of the video frame using an opaque inverse
                // bezel in the dock card color — NEVER applies SwiftUI .clipShape offscreen
                // alpha masking to WKWebView, so hardware <video> IOSurface stays 100% live!
                if videoCornerRadius > 0 {
                    PlayerCornerBezelShape(cornerRadius: videoCornerRadius)
                        .fill(dockCardColor, style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 352, height: 198)

            // Bottom metadata + transport strip
            HStack(spacing: 8) {
                if !store.settings.hideChannelAvatarInFeed {
                    ChannelAvatarView(
                        channelId: coordinator.displayChannelId,
                        channelTitle: coordinator.displayChannelTitle,
                        avatarURL: coordinator.watchDetails?.channelAvatarURL ?? coordinator.currentVideo?.channelAvatarURL,
                        size: 24
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(coordinator.displayTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(coordinator.displayChannelTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    coordinator.expandToWatchPage()
                }

                Button {
                    coordinator.seekRelative(-10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.togglePlayPause()
                } label: {
                    Image(systemName: coordinator.isActivelyPlaying ? "pause.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                        .frame(width: 26, height: 26)
                        .background(store.settings.resolvedAccentColor, in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.playNext()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(!coordinator.hasNextVideo)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 352)
            .contentShape(Rectangle())
            .simultaneousGesture(cardDragGesture)
        }
        .padding(.horizontal, 7)
        .padding(.top, 4)
        .padding(.bottom, 7)
        .background(
            RoundedRectangle(cornerRadius: outerCardRadius, style: .continuous)
                .fill(dockCardColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: outerCardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.38), radius: 22, y: 10)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

/// Even-odd inverse rounded-rect path that paints ONLY the four tiny outer corner wedges.
/// Shared by `MacMiniPlayerView` and `MacWatchView` so `Card Corner Style` rounds video
/// players without ever applying SwiftUI `.clipShape` offscreen alpha masking to `WKWebView`.
struct PlayerCornerBezelShape: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect.insetBy(dx: -0.5, dy: -0.5))
        path.addRoundedRect(
            in: rect,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )
        return path
    }
}
#endif
