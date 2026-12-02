#if os(macOS)
import SmartTubeIOSCore
import SwiftUI
import WebKit

// MARK: - ChatBubbleRow

struct ChatBubbleRow: View {
    let message: LiveChatMessage
    let accentColor: Color
    let onSeek: (Double) -> Void

    var body: some View {
        let highlightColor = message.paidBackgroundHex.flatMap { Color(hex: $0) }
        HStack(alignment: .top, spacing: 8) {
            AsyncImage(url: message.authorAvatarURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(Color.secondary.opacity(0.25))
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        )
                }
            }
            .frame(width: 26, height: 26)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(message.authorName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(
                            message.isOwner
                                ? Color.yellow
                                : (message.isModerator ? Color.blue : .secondary)
                        )
                        .lineLimit(1)
                    if message.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    if let offset = message.videoOffsetSeconds {
                        Button {
                            onSeek(offset)
                        } label: {
                            Text(formatDuration(offset))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else if !message.timestampText.isEmpty {
                        Text(message.timestampText)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                    if let paid = message.paidAmountText {
                        Text(paid)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(message.message)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(
            (highlightColor?.opacity(0.25)) ?? Color.primary.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }
}

// MARK: - WatchCompactVideoRow

struct WatchCompactVideoRow: View {
    let video: Video
    let cornerRadius: CGFloat
    let onSelect: () -> Void
    let onQueue: (() -> Void)?

    @Environment(SettingsStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                        AsyncImage(url: video.highQualityThumbnailURL ?? video.thumbnailURL) { phase in
                            if case .success(let img) = phase {
                                img.resizable().scaledToFill()
                            } else {
                                Rectangle().fill(Color.secondary.opacity(0.2))
                            }
                        }
                        .frame(width: 148, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))

                        if !store.settings.hideDurationBadge && !video.formattedDuration.isEmpty {
                            let badgeBg = video.isLive ? Color.red : Color.black.opacity(0.78)
                            Text(video.isLive ? "LIVE" : video.formattedDuration)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(badgeBg, in: RoundedRectangle(cornerRadius: 4))
                                .padding(5)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            (store.settings.deArrowEnabled ? video.deArrowTitle : nil) ?? video.title
                        )
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)

                        if !video.channelTitle.isEmpty {
                            Text(video.channelTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 4) {
                            if !store.settings.hideViewCountInFeed && !video.formattedViewCount.isEmpty {
                                Text(video.formattedViewCount)
                            }
                            if !store.settings.hidePublishDateInFeed,
                                let pub = video.publishedTimeText, !pub.isEmpty
                            {
                                Text("· \(pub)")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onQueue {
                Button(action: onQueue) {
                    Image(systemName: "text.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Add to Queue")
            }
        }
        .padding(6)
    }
}

// MARK: - YouTubeLiveChatEmbedView

struct YouTubeLiveChatEmbedView: NSViewRepresentable {
    let videoId: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        loadChat(in: webView)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url?.absoluteString.contains(videoId) != true {
            loadChat(in: nsView)
        }
    }

    private func loadChat(in webView: WKWebView) {
        let raw = "https://www.youtube.com/live_chat?v=\(videoId)&embed_domain=www.youtube.com"
        guard let url = URL(string: raw) else { return }
        var request = URLRequest(url: url)
        request.setValue("https://www.youtube.com/watch?v=\(videoId)", forHTTPHeaderField: "Referer")
        webView.load(request)
    }
}
#endif
