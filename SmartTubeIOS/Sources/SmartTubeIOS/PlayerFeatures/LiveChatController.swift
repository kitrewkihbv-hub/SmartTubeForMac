#if !os(tvOS)
import Foundation
import Observation
import SmartTubeIOSCore
import os

private let chatLog = Logger(subsystem: "com.void.smarttube.app", category: "LiveChat")

// MARK: - LiveChatController

/// Drives the Watch Page Chat Viewer across both live streams (via InnerTube live_chat
/// polling) and standard VODs (converting comments & timestamped moments into a synced chat stream).
@MainActor
@Observable
public final class LiveChatController {

    public enum ChatSourceMode: String, CaseIterable, Sendable {
        case nativeStream = "Chat Stream"
        case webEmbed = "YouTube Live Embed"
    }

    public enum VODFilter: String, CaseIterable, Sendable {
        case all = "All"
        case timed = "Timed Moments"
    }

    public private(set) var liveMessages: [LiveChatMessage] = []
    public private(set) var isPolling: Bool = false
    public private(set) var hasNativeLiveChat: Bool = false
    public private(set) var isReplayChat: Bool = false
    public var isPausedByUser: Bool = false
    public var autoSyncTimeline: Bool = true
    public var filterQuery: String = ""
    public var vodFilter: VODFilter = .all
    public var sourceMode: ChatSourceMode = .nativeStream

    private let api: InnerTubeAPI
    private var pollTask: Task<Void, Never>?
    private var seenMessageIds: Set<String> = []
    private static let maxBufferedMessages = 250

    public init(api: InnerTubeAPI) {
        self.api = api
    }

    /// Resets state and starts live-chat polling if a continuation token is available.
    public func configure(continuationToken: String?, isReplay: Bool, isLiveVideo: Bool) {
        stop()
        liveMessages = []
        seenMessageIds = []
        isReplayChat = isReplay
        hasNativeLiveChat = continuationToken != nil
        sourceMode = .nativeStream

        guard let token = continuationToken, !token.isEmpty else {
            if isLiveVideo {
                sourceMode = .webEmbed
            }
            return
        }
        startPolling(initialToken: token, isReplay: isReplay)
    }

    /// Stops any active background polling loop.
    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }

    /// Builds chat messages from standard video comments when the video is not a live stream,
    /// extracting any `mm:ss` timestamps so messages can sync with playback time.
    public func synthesizedMessages(from comments: [Comment], currentPlaybackTime: Double) -> [LiveChatMessage] {
        let converted: [LiveChatMessage] = comments.map { comment in
            let firstTimestamp = findTimestamps(in: comment.text).first?.seconds
            return LiveChatMessage(
                id: comment.id,
                authorName: comment.author.isEmpty ? "Viewer" : comment.author,
                authorAvatarURL: comment.authorAvatarURL,
                message: comment.text,
                timestampText: firstTimestamp.map { formatDuration($0) } ?? comment.publishedTime,
                videoOffsetSeconds: firstTimestamp,
                paidAmountText: comment.likeCount.isEmpty ? nil : "👍 \(comment.likeCount)"
            )
        }

        let filteredByMode: [LiveChatMessage]
        switch vodFilter {
        case .all:
            filteredByMode = converted
        case .timed:
            let timed = converted.filter { $0.videoOffsetSeconds != nil }
                .sorted { ($0.videoOffsetSeconds ?? 0) < ($1.videoOffsetSeconds ?? 0) }
            if currentPlaybackTime > 1 {
                let unlocked = timed.filter { ($0.videoOffsetSeconds ?? 0) <= currentPlaybackTime + 15 }
                filteredByMode = unlocked.isEmpty ? timed : unlocked
            } else {
                filteredByMode = timed
            }
        }

        return applyQueryFilter(to: filteredByMode)
    }

    /// Returns all timestamped messages across live replay and comments, sorted chronologically,
    /// used to render the interactive Chat Timeline activity graph and scrubber.
    public func allTimedMessages(from comments: [Comment]) -> [LiveChatMessage] {
        let liveTimed = liveMessages.filter { $0.videoOffsetSeconds != nil }
        if !liveTimed.isEmpty {
            return liveTimed.sorted { ($0.videoOffsetSeconds ?? 0) < ($1.videoOffsetSeconds ?? 0) }
        }
        return comments.compactMap { comment -> LiveChatMessage? in
            guard let sec = findTimestamps(in: comment.text).first?.seconds else { return nil }
            return LiveChatMessage(
                id: comment.id,
                authorName: comment.author.isEmpty ? "Viewer" : comment.author,
                authorAvatarURL: comment.authorAvatarURL,
                message: comment.text,
                timestampText: formatDuration(sec),
                videoOffsetSeconds: sec,
                paidAmountText: comment.likeCount.isEmpty ? nil : "👍 \(comment.likeCount)"
            )
        }
        .sorted { ($0.videoOffsetSeconds ?? 0) < ($1.videoOffsetSeconds ?? 0) }
    }

    /// Returns live messages filtered by `filterQuery`.
    public var displayedLiveMessages: [LiveChatMessage] {
        applyQueryFilter(to: liveMessages)
    }

    private func applyQueryFilter(to list: [LiveChatMessage]) -> [LiveChatMessage] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.message.localizedCaseInsensitiveContains(q)
                || $0.authorName.localizedCaseInsensitiveContains(q)
        }
    }

    private func startPolling(initialToken: String, isReplay: Bool) {
        isPolling = true
        pollTask = Task { [weak self] in
            guard let self else { return }
            var currentToken: String? = initialToken
            while !Task.isCancelled, let token = currentToken {
                do {
                    let page = try await self.api.fetchLiveChatMessages(
                        continuationToken: token,
                        isReplay: isReplay
                    )
                    guard !Task.isCancelled else { break }
                    if !self.isPausedByUser {
                        var appended = self.liveMessages
                        for msg in page.messages where self.seenMessageIds.insert(msg.id).inserted {
                            appended.append(msg)
                        }
                        if appended.count > Self.maxBufferedMessages {
                            appended.removeFirst(appended.count - Self.maxBufferedMessages)
                        }
                        self.liveMessages = appended
                    }
                    currentToken = page.nextContinuationToken
                    let sleepMs = max(1800, min(page.pollDelayMs, 6000))
                    try? await Task.sleep(for: .milliseconds(sleepMs))
                } catch {
                    chatLog.debug("Live chat poll ended: \(String(describing: error), privacy: .public)")
                    try? await Task.sleep(for: .seconds(4))
                }
            }
            self.isPolling = false
        }
    }
}
#endif
