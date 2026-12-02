#if os(macOS)
import AVKit
import SmartTubeIOSCore
import SwiftUI

// MARK: - MacMiniPlayerView

/// Docked bottom-right Mini-Player card on macOS so playback continues seamlessly
/// while browsing feeds, searching, or adjusting Morphe settings.
struct MacMiniPlayerView: View {
    @Bindable var coordinator: MacPlayerCoordinator
    @Environment(SettingsStore.self) private var store

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black

                if coordinator.isPiPActive {
                    VStack(spacing: 6) {
                        Image(systemName: "pip.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.8))
                        Text("Active in PiP Window")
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
                        videoGravity: store.settings.videoGravityMode.avGravity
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
                                Image(systemName: coordinator.isPiPActive ? "pip.exit" : "pip.enter")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(7)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Toggle Floating Picture-in-Picture")
                        }

                        Spacer()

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
                    )
                }
            }
            .frame(width: 352, height: 198)

            // Bottom metadata + transport strip
            HStack(spacing: 10) {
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
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 352)
            .background(.regularMaterial)
        }
        .overlay(
            Rectangle()
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}
#endif
