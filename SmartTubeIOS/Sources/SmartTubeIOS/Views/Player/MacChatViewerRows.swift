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
                            HStack(spacing: 6) {
                                if !store.settings.hideChannelAvatarInFeed {
                                    ChannelAvatarView(
                                        channelId: video.channelId,
                                        channelTitle: video.channelTitle,
                                        avatarURL: video.channelAvatarURL,
                                        size: 18
                                    )
                                }
                                Text(video.channelTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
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

// MARK: - ChatTimelineScrubberView

/// Interactive Chat Timeline + Activity Heatmap bar that lets users see where chat/comments
/// spike across the video, scrub directly to any moment, and auto-sync chat with video time.
struct ChatTimelineScrubberView: View {
    let currentTime: Double
    let duration: Double
    let timedMessages: [LiveChatMessage]
    let chapters: [Chapter]
    let accentColor: Color
    @Binding var autoSync: Bool
    let onSeekAndJump: (Double) -> Void

    private static let binCount = 28

    private var effectiveDuration: Double {
        if duration > 1 { return duration }
        let maxMsg = timedMessages.compactMap(\.videoOffsetSeconds).max() ?? 0
        return max(maxMsg, 60)
    }

    private var activityBins: [Double] {
        let total = effectiveDuration
        guard total > 0 else { return Array(repeating: 0.15, count: Self.binCount) }
        var counts = Array(repeating: 0, count: Self.binCount)
        for msg in timedMessages {
            guard let sec = msg.videoOffsetSeconds, sec >= 0 else { continue }
            let idx = min(Self.binCount - 1, max(0, Int((sec / total) * Double(Self.binCount))))
            counts[idx] += 1
        }
        let peak = max(1, counts.max() ?? 1)
        return counts.map { count in
            timedMessages.isEmpty ? 0.22 : max(0.16, Double(count) / Double(peak))
        }
    }

    var body: some View {
        let total = effectiveDuration
        let progress = min(1.0, max(0.0, currentTime / max(1, total)))
        let bins = activityBins

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accentColor)
                Text("\(formatDuration(currentTime)) / \(formatDuration(total))")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                if !timedMessages.isEmpty {
                    Text("· \(timedMessages.count) timed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    autoSync.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: autoSync ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                        Text("Sync")
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        autoSync ? accentColor.opacity(0.18) : Color.primary.opacity(0.07),
                        in: Capsule()
                    )
                    .foregroundStyle(autoSync ? accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Auto-scroll chat along with the video timeline")
            }

            // Interactive Heatmap + Playhead Scrubber
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let height = geo.size.height
                let playheadX = width * progress

                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))

                    // 28-bin chat activity sparkline bars
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(0..<bins.count, id: \.self) { idx in
                            let binProgress = (Double(idx) + 0.5) / Double(bins.count)
                            let isPast = binProgress <= progress
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isPast ? accentColor : Color.primary.opacity(0.22))
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: 4,
                                    maxHeight: max(4, (height - 6) * bins[idx])
                                )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)

                    // Chapter tick marks
                    ForEach(chapters) { chap in
                        if chap.startTime > 0 && chap.startTime < total {
                            let xPos = width * (chap.startTime / total)
                            Rectangle()
                                .fill(Color.white.opacity(0.55))
                                .frame(width: 1.5, height: height)
                                .offset(x: xPos)
                        }
                    }

                    // Active playhead indicator
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 3, height: height + 2)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: min(max(0, playheadX - 1.5), width - 3))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = min(1.0, max(0.0, value.location.x / width))
                            onSeekAndJump(ratio * total)
                        }
                )
            }
            .frame(height: 26)

            // Quick-jump moment pills when timed messages exist
            if !timedMessages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(sampledMoments(from: timedMessages, maxCount: 8)) { moment in
                            if let sec = moment.videoOffsetSeconds {
                                Button {
                                    onSeekAndJump(sec)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(formatDuration(sec))
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                        Text(moment.authorName)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func sampledMoments(from list: [LiveChatMessage], maxCount: Int) -> [LiveChatMessage] {
        guard list.count > maxCount else { return list }
        let step = Double(list.count - 1) / Double(max(1, maxCount - 1))
        return (0..<maxCount).map { idx in
            list[min(list.count - 1, Int((Double(idx) * step).rounded()))]
        }
    }
}
#endif
