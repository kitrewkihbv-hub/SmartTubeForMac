import Foundation
import os

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let watchLog = Logger(subsystem: appSubsystem, category: "WatchMetadata")

// MARK: - WatchDetails

/// Enriched metadata for the desktop/watch page: full description, channel avatar,
/// subscriber count, formatted views/date, like count, chapters, and live-chat token.
public struct WatchDetails: Sendable {
    public let videoId: String
    public let title: String
    public let descriptionText: String
    public let channelId: String?
    public let channelTitle: String
    public let channelAvatarURL: URL?
    public let subscriberCountText: String?
    public let viewCountText: String?
    public let publishedDateText: String?
    public let likeCountText: String?
    public let isLive: Bool
    public let liveChatContinuationToken: String?
    public let isLiveChatReplay: Bool
    public let chapters: [Chapter]

    public init(
        videoId: String,
        title: String,
        descriptionText: String,
        channelId: String? = nil,
        channelTitle: String,
        channelAvatarURL: URL? = nil,
        subscriberCountText: String? = nil,
        viewCountText: String? = nil,
        publishedDateText: String? = nil,
        likeCountText: String? = nil,
        isLive: Bool = false,
        liveChatContinuationToken: String? = nil,
        isLiveChatReplay: Bool = false,
        chapters: [Chapter] = []
    ) {
        self.videoId = videoId
        self.title = title
        self.descriptionText = descriptionText
        self.channelId = channelId
        self.channelTitle = channelTitle
        self.channelAvatarURL = channelAvatarURL
        self.subscriberCountText = subscriberCountText
        self.viewCountText = viewCountText
        self.publishedDateText = publishedDateText
        self.likeCountText = likeCountText
        self.isLive = isLive
        self.liveChatContinuationToken = liveChatContinuationToken
        self.isLiveChatReplay = isLiveChatReplay
        self.chapters = chapters
    }
}

// MARK: - LiveChatMessage & LiveChatPage

/// A single message rendered in the Watch Page Chat Viewer.
public struct LiveChatMessage: Identifiable, Hashable, Sendable {
    public let id: String
    public let authorName: String
    public let authorAvatarURL: URL?
    public let message: String
    public let timestampText: String
    public let videoOffsetSeconds: Double?
    public let isModerator: Bool
    public let isOwner: Bool
    public let isVerified: Bool
    public let paidAmountText: String?
    public let paidBackgroundHex: String?

    public init(
        id: String,
        authorName: String,
        authorAvatarURL: URL? = nil,
        message: String,
        timestampText: String = "",
        videoOffsetSeconds: Double? = nil,
        isModerator: Bool = false,
        isOwner: Bool = false,
        isVerified: Bool = false,
        paidAmountText: String? = nil,
        paidBackgroundHex: String? = nil
    ) {
        self.id = id
        self.authorName = authorName
        self.authorAvatarURL = authorAvatarURL
        self.message = message
        self.timestampText = timestampText
        self.videoOffsetSeconds = videoOffsetSeconds
        self.isModerator = isModerator
        self.isOwner = isOwner
        self.isVerified = isVerified
        self.paidAmountText = paidAmountText
        self.paidBackgroundHex = paidBackgroundHex
    }
}

/// Paginated batch of live-chat messages and the next continuation token.
public struct LiveChatPage: Sendable {
    public let messages: [LiveChatMessage]
    public let nextContinuationToken: String?
    public let pollDelayMs: Int

    public init(messages: [LiveChatMessage], nextContinuationToken: String?, pollDelayMs: Int = 3000) {
        self.messages = messages
        self.nextContinuationToken = nextContinuationToken
        self.pollDelayMs = pollDelayMs
    }
}

/// Community dislike/like counters returned by ReturnYouTubeDislike.
public struct ReturnDislikeVotes: Codable, Sendable {
    public let likes: Int
    public let dislikes: Int
    public let viewCount: Int?
}

// MARK: - InnerTubeAPI Watch & Live Chat Endpoints

extension InnerTubeAPI {

    /// Fetches rich watch-page metadata, description, channel owner details, and any
    /// active or replay live-chat continuation token for `videoId`.
    public func fetchWatchDetails(videoId: String) async throws -> WatchDetails {
        var nextBody = makeBody(client: webClientContext)
        nextBody["videoId"] = videoId
        let nextData = try await post(endpoint: "next", body: nextBody)

        var playerBody = makeBody(client: webClientContext)
        playerBody["videoId"] = videoId
        playerBody["racyCheckOk"] = true
        playerBody["contentCheckOk"] = true
        let playerData = try? await post(endpoint: "player", body: playerBody)

        return parseWatchDetails(videoId: videoId, nextJSON: nextData, playerJSON: playerData)
    }

    /// Polls InnerTube `live_chat/get_live_chat` or `live_chat/get_live_chat_replay`
    /// for live stream or premiere chat messages.
    public func fetchLiveChatMessages(
        continuationToken: String,
        isReplay: Bool = false,
        playerOffsetMs: Int? = nil
    ) async throws -> LiveChatPage {
        var body = makeBody(client: webClientContext, continuationToken: continuationToken)
        if isReplay, let offset = playerOffsetMs {
            body["currentPlayerState"] = ["playerOffsetMs": String(max(0, offset))]
        }
        let endpoint = isReplay ? "live_chat/get_live_chat_replay" : "live_chat/get_live_chat"
        let data = try await post(endpoint: endpoint, body: body)
        return parseLiveChatPage(from: data)
    }

    /// Queries the public ReturnYouTubeDislike endpoint for community dislike estimates.
    public func fetchReturnYouTubeDislikes(videoId: String) async -> ReturnDislikeVotes? {
        guard let url = URL(string: "https://returnyoutubedislikeapi.com/votes?videoId=\(videoId)") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return try JSONDecoder().decode(ReturnDislikeVotes.self, from: data)
        } catch {
            watchLog.debug("ReturnYouTubeDislike unavailable for \(videoId, privacy: .public)")
            return nil
        }
    }

    // MARK: - Parsers

    private func parseWatchDetails(
        videoId: String,
        nextJSON: [String: Any],
        playerJSON: [String: Any]?
    ) -> WatchDetails {
        let videoDetails = playerJSON?["videoDetails"] as? [String: Any]
        var title = videoDetails?["title"] as? String ?? ""
        var descriptionText = videoDetails?["shortDescription"] as? String ?? ""
        var channelId = videoDetails?["channelId"] as? String
        var channelTitle = videoDetails?["author"] as? String ?? ""
        var channelAvatarURL: URL?
        var subscriberCountText: String?
        var viewCountText: String?
        var publishedDateText: String?
        var likeCountText: String?
        let isLive = videoDetails?["isLiveContent"] as? Bool ?? false

        if let rawViews = (videoDetails?["viewCount"] as? String).flatMap({ Int($0) }) {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            if let formatted = formatter.string(from: NSNumber(value: rawViews)) {
                viewCountText = "\(formatted) views"
            }
        }

        func walkPrimarySecondary(_ obj: Any, depth: Int = 0) {
            guard depth < 40 else { return }
            if let dict = obj as? [String: Any] {
                if let primary = dict["videoPrimaryInfoRenderer"] as? [String: Any] {
                    if title.isEmpty, let titleDict = primary["title"] as? [String: Any],
                        let parsedTitle = extractText(titleDict)
                    {
                        title = parsedTitle
                    }
                    if let vc = (primary["viewCount"] as? [String: Any])?["videoViewCountRenderer"] as? [String: Any] {
                        if let vcDict = vc["viewCount"] as? [String: Any], let text = extractText(vcDict) {
                            viewCountText = text
                        } else if let shortDict = vc["shortViewCount"] as? [String: Any],
                            let text = extractText(shortDict)
                        {
                            viewCountText = text
                        }
                    }
                    if let dateDict = primary["dateText"] as? [String: Any]
                        ?? primary["relativeDateText"] as? [String: Any]
                    {
                        publishedDateText = extractText(dateDict)
                    }
                    if likeCountText == nil {
                        likeCountText = extractLikeCount(from: primary)
                    }
                }
                if let secondary = dict["videoSecondaryInfoRenderer"] as? [String: Any] {
                    if descriptionText.isEmpty {
                        if let attrDesc = (secondary["attributedDescription"] as? [String: Any])?["content"] as? String,
                            !attrDesc.isEmpty
                        {
                            descriptionText = attrDesc
                        } else if let descDict = secondary["description"] as? [String: Any],
                            let parsed = extractText(descDict)
                        {
                            descriptionText = parsed
                        }
                    }
                    if let owner = (secondary["owner"] as? [String: Any])?["videoOwnerRenderer"] as? [String: Any] {
                        if let titleDict = owner["title"] as? [String: Any], let parsed = extractText(titleDict),
                            !parsed.isEmpty
                        {
                            channelTitle = parsed
                        }
                        if channelId == nil,
                            let nav = (owner["navigationEndpoint"] as? [String: Any])?["browseEndpoint"]
                                as? [String: Any],
                            let bid = nav["browseId"] as? String
                        {
                            channelId = bid
                        }
                        if let subDict = owner["subscriberCountText"] as? [String: Any] {
                            subscriberCountText = extractText(subDict)
                        }
                        if let thumbs = (owner["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]],
                            let rawURL = thumbs.last?["url"] as? String
                        {
                            let normalized = rawURL.hasPrefix("//") ? "https:\(rawURL)" : rawURL
                            channelAvatarURL = URL(string: normalized)
                        }
                    }
                }
                for value in dict.values {
                    walkPrimarySecondary(value, depth: depth + 1)
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    walkPrimarySecondary(item, depth: depth + 1)
                }
            }
        }
        walkPrimarySecondary(nextJSON)

        let (chatToken, isReplay) = extractLiveChatContinuation(from: nextJSON)
        let chapters = extractWatchChapters(from: nextJSON)

        return WatchDetails(
            videoId: videoId,
            title: title,
            descriptionText: descriptionText,
            channelId: channelId,
            channelTitle: channelTitle,
            channelAvatarURL: channelAvatarURL,
            subscriberCountText: subscriberCountText,
            viewCountText: viewCountText,
            publishedDateText: publishedDateText,
            likeCountText: likeCountText,
            isLive: isLive || (chatToken != nil && !isReplay),
            liveChatContinuationToken: chatToken,
            isLiveChatReplay: isReplay,
            chapters: chapters
        )
    }

    private func extractLikeCount(from dict: [String: Any]) -> String? {
        var found: String?
        func walk(_ obj: Any, depth: Int = 0) {
            guard found == nil, depth < 25 else { return }
            if let d = obj as? [String: Any] {
                if let vm = d["likeButtonViewModel"] as? [String: Any],
                    let toggle = (vm["likeButtonViewModel"] as? [String: Any]) ?? vm as [String: Any]?,
                    let btnVM = (toggle["toggleButtonViewModel"] as? [String: Any])?[
                        "toggleButtonViewModel"] as? [String: Any],
                    let defaultBtn = (btnVM["defaultButtonViewModel"] as? [String: Any])?[
                        "buttonViewModel"] as? [String: Any],
                    let title = defaultBtn["title"] as? String, !title.isEmpty
                {
                    found = title
                    return
                }
                for v in d.values { walk(v, depth: depth + 1) }
            } else if let a = obj as? [Any] {
                for item in a { walk(item, depth: depth + 1) }
            }
        }
        walk(dict)
        return found
    }

    private func extractLiveChatContinuation(from json: [String: Any]) -> (String?, Bool) {
        var token: String?
        var isReplay = false
        func walk(_ obj: Any, depth: Int = 0) {
            guard token == nil, depth < 35 else { return }
            if let dict = obj as? [String: Any] {
                if let chatRenderer = dict["liveChatRenderer"] as? [String: Any] {
                    isReplay = chatRenderer["isReplay"] as? Bool ?? false
                    if let conts = chatRenderer["continuations"] as? [[String: Any]] {
                        for cont in conts {
                            if let reload = (cont["reloadContinuationData"] as? [String: Any])?[
                                "continuation"] as? String
                            {
                                token = reload
                                return
                            }
                            if let timed = (cont["timedContinuationData"] as? [String: Any])?[
                                "continuation"] as? String
                            {
                                token = timed
                                return
                            }
                            if let playerSeek = (cont["liveChatReplayContinuationData"] as? [String: Any])?[
                                "continuation"] as? String
                            {
                                token = playerSeek
                                isReplay = true
                                return
                            }
                        }
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return (token, isReplay)
    }

    private func extractWatchChapters(from json: [String: Any]) -> [Chapter] {
        var chapters: [Chapter] = []
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 45 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["macroMarkersListItemRenderer"] as? [String: Any] {
                    let title = (renderer["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
                    let startTime: TimeInterval? = {
                        if let watchEndpoint = (renderer["onTap"] as? [String: Any])?["watchEndpoint"]
                            as? [String: Any]
                        {
                            let raw = watchEndpoint["startTimeSeconds"]
                            if let n = raw as? Int { return TimeInterval(n) }
                            if let n = raw as? Double { return n }
                            if let n = raw as? NSNumber { return n.doubleValue }
                        }
                        return (renderer["timeDescription"] as? [String: Any])
                            .flatMap { extractText($0) }
                            .flatMap { parseDuration($0) }
                    }()
                    if let startTime {
                        chapters.append(Chapter(title: title, startTime: startTime))
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)
        return chapters.sorted { $0.startTime < $1.startTime }
    }

    private func parseLiveChatPage(from json: [String: Any]) -> LiveChatPage {
        var messages: [LiveChatMessage] = []
        var nextToken: String?
        var delayMs = 3000

        func parseChatRenderer(_ item: [String: Any], paid: Bool = false) {
            let id = item["id"] as? String ?? UUID().uuidString
            let author = (item["authorName"] as? [String: Any]).flatMap { extractText($0) } ?? "Viewer"
            let avatarURL: URL? = {
                guard let thumbs = (item["authorPhoto"] as? [String: Any])?["thumbnails"] as? [[String: Any]],
                    let raw = thumbs.last?["url"] as? String
                else { return nil }
                return URL(string: raw.hasPrefix("//") ? "https:\(raw)" : raw)
            }()
            let msgText = (item["message"] as? [String: Any]).flatMap { extractText($0) }
                ?? (item["headerSubtext"] as? [String: Any]).flatMap { extractText($0) }
                ?? ""
            guard !msgText.isEmpty || paid else { return }

            let tsText = (item["timestampText"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            var isMod = false
            var isOwner = false
            var isVerified = false
            if let badges = item["authorBadges"] as? [[String: Any]] {
                for badgeObj in badges {
                    let badge = badgeObj["liveChatAuthorBadgeRenderer"] as? [String: Any]
                    let iconType = ((badge?["icon"] as? [String: Any])?["iconType"] as? String ?? "").uppercased()
                    if iconType.contains("MODERATOR") { isMod = true }
                    if iconType.contains("OWNER") { isOwner = true }
                    if iconType.contains("VERIFIED") { isVerified = true }
                }
            }
            let paidAmount = paid
                ? (item["purchaseAmountText"] as? [String: Any]).flatMap { extractText($0) }
                : nil
            let paidHex: String? = {
                guard paid, let colorInt = item["bodyBackgroundColor"] as? Int else { return nil }
                let rgb = colorInt & 0xFFFFFF
                return String(format: "#%06X", rgb)
            }()

            messages.append(
                LiveChatMessage(
                    id: id,
                    authorName: author,
                    authorAvatarURL: avatarURL,
                    message: msgText.isEmpty ? (paidAmount ?? "Super Chat") : msgText,
                    timestampText: tsText,
                    isModerator: isMod,
                    isOwner: isOwner,
                    isVerified: isVerified,
                    paidAmountText: paidAmount,
                    paidBackgroundHex: paidHex
                )
            )
        }

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 40 else { return }
            if let dict = obj as? [String: Any] {
                if let textMsg = dict["liveChatTextMessageRenderer"] as? [String: Any] {
                    parseChatRenderer(textMsg, paid: false)
                    return
                }
                if let paidMsg = dict["liveChatPaidMessageRenderer"] as? [String: Any] {
                    parseChatRenderer(paidMsg, paid: true)
                    return
                }
                if let timed = dict["timedContinuationData"] as? [String: Any],
                    let tok = timed["continuation"] as? String
                {
                    nextToken = tok
                    if let ms = timed["timeoutMs"] as? Int { delayMs = max(1500, ms) }
                } else if let invalidation = dict["invalidationContinuationData"] as? [String: Any],
                    let tok = invalidation["continuation"] as? String
                {
                    nextToken = tok
                    if let ms = invalidation["timeoutMs"] as? Int { delayMs = max(1500, ms) }
                } else if let replay = dict["liveChatReplayContinuationData"] as? [String: Any],
                    let tok = replay["continuation"] as? String
                {
                    nextToken = tok
                    if let ms = replay["timeUntilLastMessageMsec"] as? Int {
                        delayMs = min(max(1500, ms), 5000)
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(json)

        return LiveChatPage(messages: messages, nextContinuationToken: nextToken, pollDelayMs: delayMs)
    }
}
